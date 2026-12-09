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

    // ------------------------------------------------------------
    // Synchronizer + glitch filter (pulses <= 4 clk cycles ignored)
    // ------------------------------------------------------------
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f;
    logic scl_p, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1;
            scl_f  <= 1'b1; sda_f  <= 1'b1;
            scl_p  <= 1'b1; sda_p  <= 1'b1;
            scl_cnt <= 3'd0; sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;   scl_s2 <= scl_s1;
            sda_s1 <= sda_i; sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            if (scl_s2 != scl_f) begin
                if (scl_cnt == 3'd4) begin
                    scl_f   <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_cnt == 3'd4) begin
                    sda_f   <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & ~sda_f & sda_p;
        stop_c   = scl_f & scl_p & sda_f & ~sda_p;
    end

    // ------------------------------------------------------------
    // Protocol state machine
    // ------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE,
        S_ADDR,
        S_DATA,
        S_ACKA,
        S_ACKD,
        S_ACKE,
        S_TX,
        S_MACK,
        S_TXLOAD
    } state_t;

    state_t state;

    logic [7:0] r0, r1, r2, r3;
    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [7:0] txd;
    logic [3:0] bitcnt;
    logic       rw;
    logic       first;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = r0;
            8'd1:    rdval = r1;
            8'd2:    rdval = r2;
            8'd3:    rdval = r3;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            r0     <= 8'h00;
            r1     <= 8'h00;
            r2     <= 8'h00;
            r3     <= 8'h00;
            ptr    <= 8'h00;
            shreg  <= 8'h00;
            txd    <= 8'h00;
            bitcnt <= 4'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
        end else begin
            if (start_c) begin
                state  <= S_ADDR;
                bitcnt <= 4'd0;
                sda_o  <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (bitcnt == 4'd7) state <= S_ACKA;
                            else bitcnt <= bitcnt + 4'd1;
                        end
                    end

                    S_DATA: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sda_f};
                            if (bitcnt == 4'd7) state <= S_ACKD;
                            else bitcnt <= bitcnt + 4'd1;
                        end
                    end

                    S_ACKA: begin
                        if (scl_fall) begin
                            if (shreg[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                rw    <= shreg[0];
                                first <= 1'b1;
                                state <= S_ACKE;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    S_ACKD: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACKE;
                            if (first) begin
                                ptr   <= shreg;
                                first <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: r0 <= shreg;
                                    8'd1: r1 <= shreg;
                                    8'd2: r2 <= shreg;
                                    8'd3: r3 <= shreg;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end

                    S_ACKE: begin
                        if (scl_fall) begin
                            bitcnt <= 4'd0;
                            if (rw) begin
                                txd   <= rdval;
                                sda_o <= rdval[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_DATA;
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                        if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                sda_o <= txd[3'd7 - bitcnt[2:0]];
                            end
                        end
                    end

                    S_MACK: begin
                        sda_o <= 1'b1;
                        if (scl_rise) begin
                            if (!sda_f) state <= S_TXLOAD;
                            else        state <= S_IDLE;
                        end
                    end

                    S_TXLOAD: begin
                        if (scl_fall) begin
                            txd    <= rdval;
                            sda_o  <= rdval[7];
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd0;
                            state  <= S_TX;
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
