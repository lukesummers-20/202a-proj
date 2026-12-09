module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic din,
    output logic dout
);
    logic       s1, s2;
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1   <= 1'b1;
            s2   <= 1'b1;
            dout <= 1'b1;
            cnt  <= 3'd0;
        end else begin
            s1 <= din;
            s2 <= s1;
            if (s2 != dout) begin
                if (cnt == 3'd5) begin
                    dout <= s2;
                    cnt  <= 3'd0;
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
        S_IDLE, S_ADDR, S_ADDR_ACK, S_WRITE, S_WRITE_ACK, S_READ, S_READ_ACK
    } state_t;

    logic scl_f, sda_f, scl_d, sda_d;
    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .din(scl),   .dout(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .din(sda_i), .dout(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_d <= 1'b1;
            sda_d <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & scl_d & sda_d & ~sda_f;
    assign stop_c   = scl_f & scl_d & ~sda_d & sda_f;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txreg;
    logic [7:0] ptr;
    logic       rw;
    logic       ptr_phase;
    logic       mack;
    logic [7:0] rdata;

    always_comb begin
        case (ptr)
            8'd0: rdata = reg0_o;
            8'd1: rdata = reg1_o;
            8'd2: rdata = reg2_o;
            8'd3: rdata = reg3_o;
            8'd4: rdata = reg4_i;
            8'd5: rdata = reg5_i;
            8'd6: rdata = reg6_i;
            8'd7: rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= S_IDLE;
            sda_o     <= 1'b1;
            bitcnt    <= 4'd0;
            rw        <= 1'b0;
            ptr_phase <= 1'b0;
            mack      <= 1'b1;
        end else if (start_c) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else if (scl_rise) begin
            case (state)
                S_ADDR, S_WRITE: begin
                    shreg  <= {shreg[6:0], sda_f};
                    bitcnt <= bitcnt + 4'd1;
                end
                S_READ_ACK: mack <= sda_f;
                default: ;
            endcase
        end else if (scl_fall) begin
            case (state)
                S_ADDR: begin
                    if (bitcnt == 4'd8) begin
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            rw    <= shreg[0];
                            state <= S_ADDR_ACK;
                        end else begin
                            state <= S_IDLE;
                        end
                    end
                end
                S_ADDR_ACK: begin
                    bitcnt <= 4'd0;
                    if (rw) begin
                        txreg <= {rdata[6:0], 1'b0};
                        sda_o <= rdata[7];
                        state <= S_READ;
                    end else begin
                        sda_o     <= 1'b1;
                        ptr_phase <= 1'b1;
                        state     <= S_WRITE;
                    end
                end
                S_WRITE: begin
                    if (bitcnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WRITE_ACK;
                        if (ptr_phase) begin
                            ptr       <= shreg;
                            ptr_phase <= 1'b0;
                        end else begin
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end
                    end
                end
                S_WRITE_ACK: begin
                    sda_o  <= 1'b1;
                    bitcnt <= 4'd0;
                    state  <= S_WRITE;
                end
                S_READ: begin
                    if (bitcnt == 4'd7) begin
                        sda_o <= 1'b1;
                        ptr   <= ptr + 8'd1;
                        state <= S_READ_ACK;
                    end else begin
                        sda_o  <= txreg[7];
                        txreg  <= {txreg[6:0], 1'b0};
                        bitcnt <= bitcnt + 4'd1;
                    end
                end
                S_READ_ACK: begin
                    if (!mack) begin
                        txreg  <= {rdata[6:0], 1'b0};
                        sda_o  <= rdata[7];
                        bitcnt <= 4'd0;
                        state  <= S_READ;
                    end else begin
                        sda_o <= 1'b1;
                        state <= S_IDLE;
                    end
                end
                default: sda_o <= 1'b1;
            endcase
        end
    end
endmodule
