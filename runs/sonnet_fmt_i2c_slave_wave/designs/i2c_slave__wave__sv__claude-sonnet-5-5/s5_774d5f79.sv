module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s0, s1;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s0   <= 1'b1;
            s1   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s0 <= din;
            s1 <= s0;
            if (s1 == dout) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                dout <= s1;
                cnt  <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [1:0] {
        S_IDLE = 2'd0,
        S_ADDR = 2'd1,
        S_WR   = 2'd2,
        S_RD   = 2'd3
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    logic [3:0] bitcnt;
    logic [7:0] shift;
    logic [7:0] tx;
    logic [7:0] pointer;
    logic       addr_phase;
    logic       need_ptr;

    logic ev_start, ev_stop, ev_rise, ev_fall;
    logic [7:0] full_byte;
    logic [7:0] rd_data;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    assign ev_start = scl_f &&  sda_p && !sda_f;
    assign ev_stop  = scl_f && !sda_p &&  sda_f;
    assign ev_rise  = scl_f && !scl_p;
    assign ev_fall  = !scl_f && scl_p;

    assign full_byte = {shift[6:0], sda_f};

    always_comb begin
        case (pointer)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state      <= S_IDLE;
            sda_o      <= 1'b1;
            bitcnt     <= 4'd0;
            shift      <= 8'h00;
            tx         <= 8'h00;
            pointer    <= 8'h00;
            addr_phase <= 1'b0;
            need_ptr   <= 1'b0;
            reg0_o     <= 8'h00;
            reg1_o     <= 8'h00;
            reg2_o     <= 8'h00;
            reg3_o     <= 8'h00;
        end else begin
            if (ev_start) begin
                state      <= S_ADDR;
                bitcnt     <= 4'd0;
                sda_o      <= 1'b1;
                addr_phase <= 1'b0;
                need_ptr   <= 1'b0;
            end else if (ev_stop) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
                bitcnt <= 4'd0;
            end else if (state != S_IDLE) begin
                if (ev_rise) begin
                    if (bitcnt < 4'd9)
                        bitcnt <= bitcnt + 4'd1;
                    case (state)
                        S_ADDR: begin
                            if (bitcnt < 4'd8) shift <= full_byte;
                            if (bitcnt == 4'd7) begin
                                if (full_byte[7:1] == 7'h3C) begin
                                    state      <= full_byte[0] ? S_RD : S_WR;
                                    addr_phase <= 1'b1;
                                    need_ptr   <= !full_byte[0];
                                end else begin
                                    state <= S_IDLE;
                                end
                            end
                        end
                        S_WR: begin
                            if (bitcnt < 4'd8) shift <= full_byte;
                            if (bitcnt == 4'd7) begin
                                if (need_ptr) begin
                                    pointer  <= full_byte;
                                    need_ptr <= 1'b0;
                                end else begin
                                    pointer <= pointer + 8'd1;
                                    case (pointer)
                                        8'd0:    reg0_o <= full_byte;
                                        8'd1:    reg1_o <= full_byte;
                                        8'd2:    reg2_o <= full_byte;
                                        8'd3:    reg3_o <= full_byte;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                        S_RD: begin
                            if (bitcnt == 4'd8 && !addr_phase && sda_f) begin
                                state <= S_IDLE; // master NACK
                            end
                        end
                        default: ;
                    endcase
                end else if (ev_fall) begin
                    if (bitcnt == 4'd8) begin
                        if (state == S_WR)
                            sda_o <= 1'b0;
                        else if (state == S_RD)
                            sda_o <= addr_phase ? 1'b0 : 1'b1;
                    end else if (bitcnt == 4'd9) begin
                        bitcnt     <= 4'd0;
                        addr_phase <= 1'b0;
                        if (state == S_RD) begin
                            tx      <= rd_data;
                            sda_o   <= rd_data[7];
                            pointer <= pointer + 8'd1;
                        end else begin
                            sda_o <= 1'b1;
                        end
                    end else if (state == S_RD && bitcnt != 4'd0) begin
                        sda_o <= tx[3'd7 - bitcnt[2:0]];
                    end
                end
            end
        end
    end

endmodule
