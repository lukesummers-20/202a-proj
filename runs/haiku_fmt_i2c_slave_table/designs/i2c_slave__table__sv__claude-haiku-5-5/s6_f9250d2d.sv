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
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_WR_RX,
        S_WR_ACK,
        S_RD_TX,
        S_RD_ACK
    } state_t;

    state_t state;

    // synchronizers and glitch filter state
    logic scl_m1, scl_m2, sda_m1, sda_m2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    // protocol state
    logic [3:0] cnt;
    logic [7:0] shreg, txb, ptr, rd_val;
    logic       rw, first, ackbit;

    logic scl_rise, scl_fall, start_ev, stop_ev;

    // Synchronize inputs and apply glitch filter: a new level is accepted only
    // after it has persisted for 5 consecutive clk cycles.
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_m1 <= 1'b1;
            scl_m2 <= 1'b1;
            sda_m1 <= 1'b1;
            sda_m2 <= 1'b1;
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            scl_c  <= 3'd0;
            sda_c  <= 3'd0;
        end else begin
            scl_m1 <= scl;
            scl_m2 <= scl_m1;
            sda_m1 <= sda_i;
            sda_m2 <= sda_m1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

            if (scl_m2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_m2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_m2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_m2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end
        end
    end

    // Edge / condition detection on filtered signals
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_ev = scl_f & sda_p & ~sda_f;
        stop_ev  = scl_f & ~sda_p & sda_f;
    end

    // Read-data mux based on the pointer
    always_comb begin
        case (ptr)
            8'd0:    rd_val = reg0_o;
            8'd1:    rd_val = reg1_o;
            8'd2:    rd_val = reg2_o;
            8'd3:    rd_val = reg3_o;
            8'd4:    rd_val = reg4_i;
            8'd5:    rd_val = reg5_i;
            8'd6:    rd_val = reg6_i;
            8'd7:    rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    // Protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            cnt    <= 4'd0;
            shreg  <= 8'd0;
            txb    <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            ackbit <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state <= S_ADDR;
            cnt   <= 4'd0;
            sda_o <= 1'b1;
        end else if (stop_ev) begin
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
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            rw    <= shreg[0];
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        cnt <= 4'd0;
                        if (rw) begin
                            txb   <= rd_val;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rd_val[7];
                            state <= S_RD_TX;
                        end else begin
                            sda_o <= 1'b1;
                            first <= 1'b1;
                            state <= S_WR_RX;
                        end
                    end
                end

                S_WR_RX: begin
                    if (scl_rise) begin
                        shreg <= {shreg[6:0], sda_f};
                        cnt   <= cnt + 4'd1;
                    end else if (scl_fall && cnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WR_ACK;
                        if (first) begin
                            ptr   <= shreg;
                            first <= 1'b0;
                        end else begin
                            ptr <= ptr + 8'd1;
                            case (ptr)
                                8'd0: reg0_o <= shreg;
                                8'd1: reg1_o <= shreg;
                                8'd2: reg2_o <= shreg;
                                8'd3: reg3_o <= shreg;
                                default: ;
                            endcase
                        end
                    end
                end

                S_WR_ACK: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        cnt   <= 4'd0;
                        state <= S_WR_RX;
                    end
                end

                S_RD_TX: begin
                    if (scl_rise) begin
                        cnt <= cnt + 4'd1;
                    end else if (scl_fall) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                            state <= S_RD_ACK;
                        end else begin
                            sda_o <= txb[3'd7 - cnt[2:0]];
                        end
                    end
                end

                S_RD_ACK: begin
                    if (scl_rise) begin
                        ackbit <= sda_f;
                    end else if (scl_fall) begin
                        if (ackbit == 1'b0) begin
                            txb   <= rd_val;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rd_val[7];
                            cnt   <= 4'd0;
                            state <= S_RD_TX;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
