module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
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
    typedef enum logic [3:0] {
        IDLE, ADDR, A_WAIT, A_ACK, RX, R_WAIT, R_ACK, TX, TX_ACK, TX_ACK2
    } st_t;

    st_t        st;
    logic       scl_f, sda_f, scl_p, sda_p;
    logic       scl_rise, scl_fall, start_c, stop_c;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic [2:0] bitcnt;
    logic [7:0] ptr;
    logic       rw;
    logic       isptr;
    logic [7:0] rdval;
    logic [7:0] rbyte;
    logic [7:0] abyte;

    i2c_glitch_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_glitch_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & scl_p & sda_p & ~sda_f;
    assign stop_c   = scl_f & scl_p & ~sda_p & sda_f;

    assign rbyte = {shreg[6:0], sda_f};
    assign abyte = {shreg[6:0], sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st     <= IDLE;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            sda_o  <= 1'b1;
            shreg  <= 8'h00;
            txsh   <= 8'h00;
            bitcnt <= 3'd0;
            ptr    <= 8'h00;
            rw     <= 1'b0;
            isptr  <= 1'b0;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;

            if (start_c) begin
                st     <= ADDR;
                bitcnt <= 3'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                st    <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (st)
                    IDLE: sda_o <= 1'b1;

                    ADDR: begin
                        if (scl_rise) begin
                            shreg <= abyte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                if (abyte[7:1] == 7'h3C) begin
                                    rw <= abyte[0];
                                    st <= A_WAIT;
                                end else begin
                                    st <= IDLE;
                                end
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    A_WAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            st    <= A_ACK;
                        end
                    end

                    A_ACK: begin
                        if (scl_fall) begin
                            bitcnt <= 3'd0;
                            if (rw) begin
                                sda_o <= rdval[7];
                                txsh  <= {rdval[6:0], 1'b0};
                                st    <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                isptr <= 1'b1;
                                st    <= RX;
                            end
                        end
                    end

                    RX: begin
                        if (scl_rise) begin
                            shreg <= rbyte;
                            if (bitcnt == 3'd7) begin
                                bitcnt <= 3'd0;
                                st     <= R_WAIT;
                                if (isptr) begin
                                    ptr   <= rbyte;
                                    isptr <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0:    reg0_o <= rbyte;
                                        8'd1:    reg1_o <= rbyte;
                                        8'd2:    reg2_o <= rbyte;
                                        8'd3:    reg3_o <= rbyte;
                                        default: ;
                                    endcase
                                end
                            end else begin
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    R_WAIT: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            st    <= R_ACK;
                        end
                    end

                    R_ACK: begin
                        if (scl_fall) begin
                            sda_o  <= 1'b1;
                            bitcnt <= 3'd0;
                            st     <= RX;
                        end
                    end

                    TX: begin
                        if (scl_fall) begin
                            if (bitcnt == 3'd7) begin
                                sda_o <= 1'b1;
                                ptr   <= ptr + 8'd1;
                                st    <= TX_ACK;
                            end else begin
                                sda_o  <= txsh[7];
                                txsh   <= {txsh[6:0], 1'b0};
                                bitcnt <= bitcnt + 3'd1;
                            end
                        end
                    end

                    TX_ACK: begin
                        if (scl_rise) begin
                            if (!sda_f) st <= TX_ACK2;
                            else        st <= IDLE;
                        end
                    end

                    TX_ACK2: begin
                        if (scl_fall) begin
                            sda_o  <= rdval[7];
                            txsh   <= {rdval[6:0], 1'b0};
                            bitcnt <= 3'd0;
                            st     <= TX;
                        end
                    end

                    default: st <= IDLE;
                endcase
            end
        end
    end
endmodule
