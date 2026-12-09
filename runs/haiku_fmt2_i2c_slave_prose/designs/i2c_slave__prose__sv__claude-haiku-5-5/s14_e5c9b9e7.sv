module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic [2:0] cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            q   <= 1'b1;
            cnt <= 3'd0;
        end else if (d != q) begin
            if (cnt == 3'd4) begin
                q   <= d;
                cnt <= 3'd0;
            end else begin
                cnt <= cnt + 3'd1;
            end
        end else begin
            cnt <= 3'd0;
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
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_ACKA = 3'd2,
        S_WR   = 3'd3,
        S_WACK = 3'd4,
        S_RD   = 3'd5,
        S_RACK = 3'd6
    } state_t;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] txsh;
    logic       first;
    logic       ackd;
    logic       ptr_dummy;

    logic [7:0] ptr;

    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic scl_d, sda_d;

    logic scl_rise, scl_fall, start_ev, stop_ev;
    logic [7:0] rdval;

    // Synchronizers
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1;
            scl_s2 <= 1'b1;
            sda_s1 <= 1'b1;
            sda_s2 <= 1'b1;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
        end
    end

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl_s2), .q(scl_f));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_s2), .q(sda_f));

    // Edge / condition detection
    always_comb begin
        scl_rise = scl_f & ~scl_d;
        scl_fall = ~scl_f & scl_d;
        start_ev = sda_d & ~sda_f & scl_f;
        stop_ev  = ~sda_d & sda_f & scl_f;
    end

    // Read value selected by the pointer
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
            state   <= S_IDLE;
            bitcnt  <= 4'd0;
            shreg   <= 8'd0;
            txsh    <= 8'd0;
            first   <= 1'b1;
            ackd    <= 1'b0;
            sda_o   <= 1'b1;
            ptr     <= 8'd0;
            reg0_o  <= 8'd0;
            reg1_o  <= 8'd0;
            reg2_o  <= 8'd0;
            reg3_o  <= 8'd0;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
        end else begin
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (start_ev) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
                first  <= 1'b1;
            end else if (stop_ev) begin
                state  <= S_IDLE;
                sda_o  <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        // ignore bus until next START
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end
                        if (scl_fall && bitcnt == 4'd8) begin
                            bitcnt <= 4'd0;
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= S_ACKA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ACKA: begin
                        if (scl_fall) begin
                            if (shreg[0] == 1'b0) begin
                                // write transfer
                                sda_o  <= 1'b1;
                                state  <= S_WR;
                                bitcnt <= 4'd0;
                            end else begin
                                // read transfer: send first bit
                                sda_o  <= rdval[7];
                                txsh   <= {rdval[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                ptr    <= ptr + 8'd1;
                                state  <= S_RD;
                            end
                        end
                    end

                    S_WR: begin
                        if (scl_rise && bitcnt != 4'd8) begin
                            shreg  <= {shreg[6:0], sda_f};
                            bitcnt <= bitcnt + 4'd1;
                        end
                        if (scl_fall && bitcnt == 4'd8) begin
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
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
                            sda_o  <= 1'b0;
                            bitcnt <= 4'd0;
                            state  <= S_WACK;
                        end
                    end

                    S_WACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_WR;
                        end
                    end

                    S_RD: begin
                        if (scl_fall) begin
                            if (bitcnt != 4'd8) begin
                                sda_o  <= txsh[7];
                                txsh   <= {txsh[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                            end else begin
                                sda_o  <= 1'b1;
                                bitcnt <= 4'd0;
                                state  <= S_RACK;
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            ackd <= ~sda_f;
                        end
                        if (scl_fall) begin
                            if (ackd) begin
                                sda_o  <= rdval[7];
                                txsh   <= {rdval[6:0], 1'b0};
                                bitcnt <= 4'd1;
                                ptr    <= ptr + 8'd1;
                                state  <= S_RD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
