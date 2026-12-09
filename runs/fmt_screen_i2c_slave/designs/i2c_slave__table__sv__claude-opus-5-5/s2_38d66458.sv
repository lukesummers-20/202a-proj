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

    // ------------------------------------------------------------------
    // Synchronizers + glitch filters
    // ------------------------------------------------------------------
    typedef struct packed {
        logic       s1;
        logic       s2;
        logic       filt;
        logic [2:0] cnt;
    } filt_t;

    filt_t fscl, fsda;
    logic  scl_q, sda_q;

    always_ff @(posedge clk) begin
        if (rst) begin
            fscl  <= '{s1:1'b1, s2:1'b1, filt:1'b1, cnt:3'd0};
            fsda  <= '{s1:1'b1, s2:1'b1, filt:1'b1, cnt:3'd0};
            scl_q <= 1'b1;
            sda_q <= 1'b1;
        end else begin
            fscl.s1 <= scl;
            fscl.s2 <= fscl.s1;
            if (fscl.s2 == fscl.filt) fscl.cnt <= 3'd0;
            else if (fscl.cnt == 3'd6) begin
                fscl.filt <= fscl.s2;
                fscl.cnt  <= 3'd0;
            end else fscl.cnt <= fscl.cnt + 3'd1;

            fsda.s1 <= sda_i;
            fsda.s2 <= fsda.s1;
            if (fsda.s2 == fsda.filt) fsda.cnt <= 3'd0;
            else if (fsda.cnt == 3'd6) begin
                fsda.filt <= fsda.s2;
                fsda.cnt  <= 3'd0;
            end else fsda.cnt <= fsda.cnt + 3'd1;

            scl_q <= fscl.filt;
            sda_q <= fsda.filt;
        end
    end

    logic scl_f, sda_f;
    assign scl_f = fscl.filt;
    assign sda_f = fsda.filt;

    logic start_c, stop_c, scl_rise, scl_fall;
    assign start_c  = scl_f && scl_q && sda_q && !sda_f;
    assign stop_c   = scl_f && scl_q && !sda_q && sda_f;
    assign scl_rise = scl_f && !scl_q;
    assign scl_fall = !scl_f && scl_q;

    // ------------------------------------------------------------------
    // Protocol FSM
    // ------------------------------------------------------------------
    typedef enum logic [2:0] {
        S_IDLE, S_ADDR, S_ADDR_ACK, S_RX, S_RX_ACK, S_TX, S_TX_ACK
    } state_t;

    state_t     state;
    logic [3:0] bitcnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic       rw;
    logic       first;
    logic       mack;

    logic [7:0] rd_val;
    always_comb begin
        case (ptr)
            8'd0: rd_val = reg0_o;
            8'd1: rd_val = reg1_o;
            8'd2: rd_val = reg2_o;
            8'd3: rd_val = reg3_o;
            8'd4: rd_val = reg4_i;
            8'd5: rd_val = reg5_i;
            8'd6: rd_val = reg6_i;
            8'd7: rd_val = reg7_i;
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            bitcnt <= 4'd0;
            shreg  <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            mack   <= 1'b0;
            ptr    <= 8'd0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_c) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE: sda_o <= 1'b1;

                S_ADDR: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        if (shreg[7:1] == 7'h3C) begin
                            rw    <= shreg[0];
                            sda_o <= 1'b0;
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_IDLE;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        if (rw) begin
                            sda_o  <= rd_val[7];
                            shreg  <= {rd_val[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd1;
                            state  <= S_TX;
                        end else begin
                            sda_o  <= 1'b1;
                            bitcnt <= 4'd0;
                            first  <= 1'b1;
                            state  <= S_RX;
                        end
                    end
                end

                S_RX: begin
                    if (scl_rise && bitcnt < 4'd8) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_RX_ACK;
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
                    end
                end

                S_RX_ACK: begin
                    if (scl_fall) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                        state  <= S_RX;
                    end
                end

                S_TX: begin
                    if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            mack  <= 1'b0;
                            state <= S_TX_ACK;
                        end else begin
                            sda_o  <= shreg[7];
                            shreg  <= {shreg[6:0], 1'b0};
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end
                end

                S_TX_ACK: begin
                    if (scl_rise) begin
                        mack <= !sda_f;
                    end else if (scl_fall) begin
                        if (mack) begin
                            sda_o  <= rd_val[7];
                            shreg  <= {rd_val[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            bitcnt <= 4'd1;
                            state  <= S_TX;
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
