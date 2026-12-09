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
        S_IDLE     = 3'd0,
        S_ADDR     = 3'd1,
        S_ADDR_ACK = 3'd2,
        S_WR_RX    = 3'd3,
        S_WR_ACK   = 3'd4,
        S_RD_TX    = 3'd5,
        S_NOP      = 3'd6
    } state_t;

    state_t      state;
    logic [7:0]  ptr;
    logic [7:0]  shreg;
    logic [7:0]  txb;
    logic [3:0]  bitcnt;
    logic        wr_first;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_p;
    logic sda_s1, sda_s2, sda_f, sda_p;
    logic [2:0] scl_cnt, sda_cnt;

    // edge events
    logic scl_rise, scl_fall, sda_rise, sda_fall;
    logic start_ev, stop_ev;

    // read value of the register selected by the pointer
    logic [7:0] rd_now;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1  <= 1'b1;
            scl_s2  <= 1'b1;
            scl_f   <= 1'b1;
            scl_p   <= 1'b1;
            scl_cnt <= 3'd0;
            sda_s1  <= 1'b1;
            sda_s2  <= 1'b1;
            sda_f   <= 1'b1;
            sda_p   <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            scl_p  <= scl_f;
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

            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            sda_p  <= sda_f;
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

    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        sda_rise = sda_f & ~sda_p;
        sda_fall = ~sda_f & sda_p;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_now = reg0_o;
            8'd1:    rd_now = reg1_o;
            8'd2:    rd_now = reg2_o;
            8'd3:    rd_now = reg3_o;
            8'd4:    rd_now = reg4_i;
            8'd5:    rd_now = reg5_i;
            8'd6:    rd_now = reg6_i;
            8'd7:    rd_now = reg7_i;
            default: rd_now = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            ptr      <= 8'd0;
            shreg    <= 8'd0;
            txb      <= 8'd0;
            bitcnt   <= 4'd0;
            wr_first <= 1'b0;
            reg0_o   <= 8'd0;
            reg1_o   <= 8'd0;
            reg2_o   <= 8'd0;
            reg3_o   <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            bitcnt <= 4'd0;
            sda_o  <= 1'b1;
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
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        if (shreg[7:1] == 7'h3C) begin
                            sda_o <= 1'b0;
                            state <= S_ADDR_ACK;
                        end else begin
                            sda_o <= 1'b1;
                            state <= S_NOP;
                        end
                    end
                end

                S_ADDR_ACK: begin
                    if (scl_fall) begin
                        bitcnt <= 4'd0;
                        if (shreg[0]) begin
                            // read transfer: first data bit goes out now
                            sda_o <= rd_now[7];
                            txb   <= rd_now;
                            ptr   <= ptr + 8'd1;
                            state <= S_RD_TX;
                        end else begin
                            // write transfer
                            sda_o    <= 1'b1;
                            wr_first <= 1'b1;
                            state    <= S_WR_RX;
                        end
                    end
                end

                S_WR_RX: begin
                    if (scl_rise) begin
                        shreg  <= {shreg[6:0], sda_f};
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall && bitcnt == 4'd8) begin
                        sda_o <= 1'b0;
                        state <= S_WR_ACK;
                        if (wr_first) begin
                            ptr      <= shreg;
                            wr_first <= 1'b0;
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

                S_WR_ACK: begin
                    if (scl_fall) begin
                        sda_o  <= 1'b1;
                        bitcnt <= 4'd0;
                        state  <= S_WR_RX;
                    end
                end

                S_RD_TX: begin
                    if (scl_rise) begin
                        if (bitcnt == 4'd8) begin
                            if (sda_f == 1'b0) begin
                                // master acknowledged: send next byte
                                txb    <= rd_now;
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd0;
                            end else begin
                                // master did not acknowledge
                                state <= S_NOP;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end else if (scl_fall) begin
                        if (bitcnt == 4'd8)
                            sda_o <= 1'b1;
                        else
                            sda_o <= txb[3'd7 - bitcnt[2:0]];
                    end
                end

                S_NOP: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    state <= S_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
