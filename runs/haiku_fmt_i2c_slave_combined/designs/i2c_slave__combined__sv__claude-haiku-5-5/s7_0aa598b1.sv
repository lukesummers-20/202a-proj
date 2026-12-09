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
        S_IGN,      // not selected / waiting for START
        S_ADDR,     // receiving address byte
        S_AACK,     // acknowledge of address byte
        S_WRX,      // receiving a write-transfer data byte
        S_WACK,     // acknowledge of write-transfer data byte
        S_TXLOAD,   // load next byte to send
        S_TX,       // sending a data bit
        S_TXACK     // master acknowledge bit of a sent byte
    } state_t;

    state_t      state;
    logic [7:0]  sh;        // receive shift register
    logic [7:0]  tx_sh;     // transmit shift register
    logic [3:0]  cnt;       // bit counter
    logic [7:0]  ptr;       // register pointer
    logic        wfirst;    // first byte after address in write transfer
    logic        ack_m;     // master acknowledge sampled
    logic [7:0]  rd_byte;   // register selected by pointer (read value)

    // Synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_prev;
    logic sda_s1, sda_s2, sda_f, sda_prev;
    logic [2:0] scl_cnt, sda_cnt;

    logic scl_rise, scl_fall, sda_fall, sda_rise;
    logic start_ev, stop_ev;

    always_comb begin
        scl_rise = scl_f & ~scl_prev;
        scl_fall = ~scl_f & scl_prev;
        sda_fall = sda_prev & ~sda_f;
        sda_rise = ~sda_prev & sda_f;
        start_ev = sda_fall & scl_f;
        stop_ev  = sda_rise & scl_f;
    end

    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            scl_f    <= 1'b1;
            scl_prev <= 1'b1;
            scl_cnt  <= 3'd0;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            sda_f    <= 1'b1;
            sda_prev <= 1'b1;
            sda_cnt  <= 3'd0;
            state    <= S_IGN;
            sh       <= 8'h00;
            tx_sh    <= 8'h00;
            cnt      <= 4'd0;
            ptr      <= 8'h00;
            wfirst   <= 1'b0;
            ack_m    <= 1'b0;
            sda_o    <= 1'b1;
            reg0_o   <= 8'h00;
            reg1_o   <= 8'h00;
            reg2_o   <= 8'h00;
            reg3_o   <= 8'h00;
        end else begin
            // synchronize
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filter: accept a new level only after 5 consecutive clk cycles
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

            scl_prev <= scl_f;
            sda_prev <= sda_f;

            // protocol control
            if (start_ev) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IGN: begin
                        // ignore everything until START
                    end

                    S_ADDR: begin
                        if (scl_rise) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            if (sh[7:1] == 7'h3C) begin
                                sda_o <= 1'b0;
                                state <= S_AACK;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IGN;
                            end
                        end
                    end

                    S_AACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            if (sh[0]) begin
                                state <= S_TXLOAD;
                            end else begin
                                state  <= S_WRX;
                                wfirst <= 1'b1;
                            end
                        end
                    end

                    S_WRX: begin
                        if (scl_rise) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b0;
                            state <= S_WACK;
                        end
                    end

                    S_WACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_WRX;
                            if (wfirst) begin
                                ptr    <= sh;
                                wfirst <= 1'b0;
                            end else begin
                                case (ptr)
                                    8'd0: reg0_o <= sh;
                                    8'd1: reg1_o <= sh;
                                    8'd2: reg2_o <= sh;
                                    8'd3: reg3_o <= sh;
                                    default: ;
                                endcase
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end

                    S_TXLOAD: begin
                        sda_o <= rd_byte[7];
                        tx_sh <= {rd_byte[6:0], 1'b0};
                        cnt   <= 4'd1;
                        state <= S_TX;
                    end

                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= S_TXACK;
                            end else begin
                                sda_o <= tx_sh[7];
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_TXACK: begin
                        if (scl_rise) begin
                            ack_m <= ~sda_f;
                        end else if (scl_fall) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            if (ack_m)
                                state <= S_TXLOAD;
                            else
                                state <= S_IGN;
                        end
                    end

                    default: state <= S_IGN;
                endcase
            end
        end
    end

endmodule
