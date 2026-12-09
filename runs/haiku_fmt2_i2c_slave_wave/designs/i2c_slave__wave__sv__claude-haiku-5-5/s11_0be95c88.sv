module i2c_glitch_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic s1, s2;
    logic [2:0] cnt;

    // Two-flop synchronizer followed by a 5-sample stability filter.
    // Pulses of 4 clk cycles or fewer are ignored.
    always_ff @(posedge clk) begin
        if (rst) begin
            s1  <= 1'b1;
            s2  <= 1'b1;
            q   <= 1'b1;
            cnt <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 == q) begin
                cnt <= 3'd0;
            end else if (cnt == 3'd4) begin
                q   <= s2;
                cnt <= 3'd0;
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

    typedef enum logic [3:0] {
        IDLE,
        ADDR,
        ADDR_A,
        ADDR_A2,
        WR,
        WR_A,
        WR_A2,
        RD,
        RD_REL,
        RD_ACK
    } state_t;

    state_t state;

    logic sc, sd;          // filtered scl and sda
    logic scl_q, sda_q;    // previous filtered values
    logic scl_rise, scl_fall, start_c, stop_c;
    logic [2:0] cnt;
    logic [7:0] shreg;
    logic [7:0] nb;        // shift register including the bit being sampled
    logic [7:0] ptr;
    logic [7:0] rd_cur;
    logic       match;
    logic       rw;
    logic       first;
    logic       ackseen;

    i2c_glitch_filter u_scl_filt (.clk(clk), .rst(rst), .d(scl),   .q(sc));
    i2c_glitch_filter u_sda_filt (.clk(clk), .rst(rst), .d(sda_i), .q(sd));

    always_comb begin
        scl_rise = sc & ~scl_q;
        scl_fall = ~sc & scl_q;
        start_c  = sc & sda_q & ~sd;
        stop_c   = sc & ~sda_q & sd;
        nb       = {shreg[6:0], sd};
    end

    // Read data multiplexer for the register selected by the pointer
    always_comb begin
        if (ptr < 8'd4) begin
            case (ptr[1:0])
                2'd0: rd_cur = reg0_o;
                2'd1: rd_cur = reg1_o;
                2'd2: rd_cur = reg2_o;
                default: rd_cur = reg3_o;
            endcase
        end else if (ptr < 8'd8) begin
            case (ptr[1:0])
                2'd0: rd_cur = reg4_i;
                2'd1: rd_cur = reg5_i;
                2'd2: rd_cur = reg6_i;
                default: rd_cur = reg7_i;
            endcase
        end else begin
            rd_cur = 8'h00;
        end
    end

    always_ff @(posedge clk) begin
        scl_q <= sc;
        sda_q <= sd;

        if (rst) begin
            state   <= IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            cnt     <= 3'd0;
            shreg   <= 8'h00;
            match   <= 1'b0;
            rw      <= 1'b0;
            first   <= 1'b0;
            ackseen <= 1'b0;
        end else if (start_c) begin
            state <= ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_c) begin
            state <= IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                IDLE: begin
                    // wait for START
                end

                ADDR: begin
                    if (scl_rise) begin
                        shreg <= nb;
                        if (cnt == 3'd7) begin
                            match <= (nb[7:1] == 7'h3C);
                            rw    <= nb[0];
                            cnt   <= 3'd0;
                            state <= ADDR_A;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                ADDR_A: begin
                    if (scl_fall) begin
                        sda_o <= ~match;
                        state <= ADDR_A2;
                    end
                end

                ADDR_A2: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (match && rw) begin
                            state <= RD;
                            shreg <= rd_cur;
                            sda_o <= rd_cur[7];
                            cnt   <= 3'd0;
                        end else if (match) begin
                            state <= WR;
                            first <= 1'b1;
                            cnt   <= 3'd0;
                        end else begin
                            state <= IDLE;
                        end
                    end
                end

                WR: begin
                    if (scl_rise) begin
                        shreg <= nb;
                        if (cnt == 3'd7) begin
                            state <= WR_A;
                            cnt   <= 3'd0;
                            first <= 1'b0;
                            if (first) begin
                                ptr <= nb;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr < 8'd4) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= nb;
                                        2'd1: reg1_o <= nb;
                                        2'd2: reg2_o <= nb;
                                        default: reg3_o <= nb;
                                    endcase
                                end
                            end
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                WR_A: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= WR_A2;
                    end
                end

                WR_A2: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= WR;
                    end
                end

                RD: begin
                    if (scl_rise) begin
                        if (cnt == 3'd7) begin
                            state <= RD_REL;
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end else if (scl_fall) begin
                        sda_o <= shreg[6];
                        shreg <= {shreg[6:0], 1'b0};
                    end
                end

                RD_REL: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        state <= RD_ACK;
                    end
                end

                RD_ACK: begin
                    if (scl_rise) begin
                        ptr     <= ptr + 8'd1;
                        ackseen <= ~sd;
                    end else if (scl_fall) begin
                        if (ackseen) begin
                            state <= RD;
                            shreg <= rd_cur;
                            sda_o <= rd_cur[7];
                            cnt   <= 3'd0;
                        end else begin
                            state <= IDLE;
                            sda_o <= 1'b1;
                        end
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
