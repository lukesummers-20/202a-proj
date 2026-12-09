module i2c_filt #(
    parameter int N = 6
) (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [3:0] cnt;
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= '0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (cnt == N-1) begin
                    q   <= s2;
                    cnt <= '0;
                end else begin
                    cnt <= cnt + 4'd1;
                end
            end else begin
                cnt <= '0;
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
    typedef enum logic [2:0] {S_IGNORE, S_RX, S_ACK, S_TX, S_MACK} state_t;

    state_t state;

    logic scl_f, sda_f;
    logic scl_q, sda_q;

    i2c_filt #(.N(6)) u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filt #(.N(6)) u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_q;
    assign scl_fall = ~scl_f & scl_q;
    assign start_c  = scl_f & scl_q & sda_q & ~sda_f;
    assign stop_c   = scl_f & scl_q & ~sda_q & sda_f;

    logic [7:0] regs [4];
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] tx;
    logic [3:0] bitcnt;
    logic       is_addr;
    logic       got_ptr;
    logic       rw;
    logic       mack;

    assign reg0_o = regs[0];
    assign reg1_o = regs[1];
    assign reg2_o = regs[2];
    assign reg3_o = regs[3];

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = regs[0];
            8'd1:    rdata = regs[1];
            8'd2:    rdata = regs[2];
            8'd3:    rdata = regs[3];
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            state   <= S_IGNORE;
            sda_o   <= 1'b1;
            ptr     <= 8'h00;
            shreg   <= 8'h00;
            tx      <= 8'h00;
            bitcnt  <= 4'd0;
            is_addr <= 1'b0;
            got_ptr <= 1'b0;
            rw      <= 1'b0;
            mack    <= 1'b0;
            regs[0] <= 8'h00;
            regs[1] <= 8'h00;
            regs[2] <= 8'h00;
            regs[3] <= 8'h00;
        end else begin
            scl_q <= scl_f;
            sda_q <= sda_f;

            if (start_c) begin
                state   <= S_RX;
                bitcnt  <= 4'd0;
                is_addr <= 1'b1;
                got_ptr <= 1'b0;
            end else if (stop_c) begin
                state <= S_IGNORE;
            end else begin
                case (state)
                    S_IGNORE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise && bitcnt < 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end else if (scl_fall && bitcnt == 4'd8) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (shreg[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= shreg[0];
                                    state <= S_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IGNORE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACK;
                                if (!got_ptr) begin
                                    ptr     <= shreg;
                                    got_ptr <= 1'b1;
                                end else begin
                                    if (ptr < 8'd4) regs[ptr[1:0]] <= shreg;
                                    ptr <= ptr + 8'd1;
                                end
                            end
                        end
                    end

                    S_ACK: begin
                        if (scl_fall) begin
                            if (rw) begin
                                tx     <= rdata;
                                sda_o  <= rdata[7];
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                                state  <= S_TX;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RX;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                sda_o  <= tx[3'd7 - bitcnt[2:0]];
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    S_MACK: begin
                        if (scl_rise) begin
                            mack <= ~sda_f;
                        end else if (scl_fall) begin
                            if (mack) begin
                                tx     <= rdata;
                                sda_o  <= rdata[7];
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd1;
                                state  <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGNORE;
                            end
                        end
                    end

                    default: begin
                        state <= S_IGNORE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end
endmodule
