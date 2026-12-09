module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == 3'd4) begin
                    q   <= s2;
                    cnt <= 3'd0;
                end else begin
                    cnt <= cnt + 3'd1;
                end
            end else begin
                cnt <= 3'd0;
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

    typedef enum logic [2:0] {
        S_IGN   = 3'd0,
        S_RX    = 3'd1,
        S_ACKW  = 3'd2,
        S_ACK   = 3'd3,
        S_TX    = 3'd4,
        S_RACK  = 3'd5,
        S_RACKD = 3'd6
    } state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_q, sda_q;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;

    always_comb begin
        scl_rise = scl_f & ~scl_q;
        scl_fall = ~scl_f & scl_q;
        start_c  = scl_f & scl_q & sda_q & ~sda_f;
        stop_c   = scl_f & scl_q & ~sda_q & sda_f;
    end

    logic [7:0] regs0, regs1, regs2, regs3;
    assign reg0_o = regs0;
    assign reg1_o = regs1;
    assign reg2_o = regs2;
    assign reg3_o = regs3;

    logic [7:0] ptr;
    logic [7:0] shift;
    logic [2:0] bitcnt;
    logic       is_addr;
    logic       got_ptr;
    logic       rw;

    logic [7:0] rd_data;
    logic [7:0] rx_byte;

    always_comb begin
        case (ptr)
            8'd0:    rd_data = regs0;
            8'd1:    rd_data = regs1;
            8'd2:    rd_data = regs2;
            8'd3:    rd_data = regs3;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
        rx_byte = {shift[6:0], sda_f};
    end

    always_ff @(posedge clk) begin
        scl_q <= scl_f;
        sda_q <= sda_f;

        if (rst) begin
            state   <= S_IGN;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            shift   <= 8'd0;
            bitcnt  <= 3'd0;
            is_addr <= 1'b1;
            got_ptr <= 1'b0;
            rw      <= 1'b0;
        end else if (start_c) begin
            state   <= S_RX;
            bitcnt  <= 3'd0;
            is_addr <= 1'b1;
            got_ptr <= 1'b0;
        end else if (stop_c) begin
            state   <= S_IGN;
        end else begin
            case (state)
                S_IGN: begin
                    if (scl_fall) sda_o <= 1'b1;
                end

                S_RX: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                    end else if (scl_rise) begin
                        shift <= rx_byte;
                        if (bitcnt == 3'd7) begin
                            bitcnt <= 3'd0;
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (rx_byte[7:1] == 7'h3C) begin
                                    rw    <= rx_byte[0];
                                    state <= S_ACKW;
                                end else begin
                                    state <= S_IGN;
                                end
                            end else begin
                                if (!got_ptr) begin
                                    ptr     <= rx_byte;
                                    got_ptr <= 1'b1;
                                end else begin
                                    case (ptr)
                                        8'd0: regs0 <= rx_byte;
                                        8'd1: regs1 <= rx_byte;
                                        8'd2: regs2 <= rx_byte;
                                        8'd3: regs3 <= rx_byte;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                state <= S_ACKW;
                            end
                        end else begin
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_ACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= S_ACK;
                    end
                end

                S_ACK: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o  <= rd_data[7];
                            shift  <= rd_data;
                            bitcnt <= 3'd0;
                            ptr    <= ptr + 8'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= S_RACK;
                        end else begin
                            sda_o  <= shift[6];
                            shift  <= {shift[6:0], 1'b0};
                            bitcnt <= bitcnt + 3'd1;
                        end
                    end
                end

                S_RACK: begin
                    if (scl_rise) begin
                        if (!sda_f) state <= S_RACKD;
                        else        state <= S_IGN;
                    end
                end

                S_RACKD: begin
                    if (scl_fall) begin
                        sda_o  <= rd_data[7];
                        shift  <= rd_data;
                        bitcnt <= 3'd0;
                        ptr    <= ptr + 8'd1;
                        state  <= S_TX;
                    end
                end

                default: state <= S_IGN;
            endcase
        end
    end

endmodule
