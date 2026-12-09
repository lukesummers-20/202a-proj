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

    typedef enum logic [2:0] {S_IDLE, S_RX, S_ACKD, S_TX, S_ACKM} state_t;
    state_t state;

    // synchronizers
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    // glitch-filtered levels
    logic sclf, sdaf;
    logic [2:0] scl_cnt, sda_cnt;
    // delayed filtered levels for edge detection
    logic sclf_d, sdaf_d;

    logic scl_rise, scl_fall, sda_fall, sda_rise, start_c, stop_c;

    logic [7:0] sh, txsh, ptr, txbyte;
    logic [3:0] bitcnt;
    logic bdone, addrph, rd, ptr_next, mack;
    logic [7:0] r0, r1, r2, r3;

    // Synchronize inputs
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

    // Glitch filters: a level change is accepted only after 5 consecutive
    // differing samples, so pulses of 4 clk cycles or fewer are ignored.
    always_ff @(posedge clk) begin
        if (rst) begin
            sclf    <= 1'b1;
            scl_cnt <= 3'd0;
            sdaf    <= 1'b1;
            sda_cnt <= 3'd0;
        end else begin
            if (scl_s2 != sclf) begin
                if (scl_cnt == 3'd4) begin
                    sclf    <= scl_s2;
                    scl_cnt <= 3'd0;
                end else begin
                    scl_cnt <= scl_cnt + 3'd1;
                end
            end else begin
                scl_cnt <= 3'd0;
            end

            if (sda_s2 != sdaf) begin
                if (sda_cnt == 3'd4) begin
                    sdaf    <= sda_s2;
                    sda_cnt <= 3'd0;
                end else begin
                    sda_cnt <= sda_cnt + 3'd1;
                end
            end else begin
                sda_cnt <= 3'd0;
            end
        end
    end

    // Edge detection on filtered signals
    always_ff @(posedge clk) begin
        if (rst) begin
            sclf_d <= 1'b1;
            sdaf_d <= 1'b1;
        end else begin
            sclf_d <= sclf;
            sdaf_d <= sdaf;
        end
    end

    always_comb begin
        scl_rise = sclf & ~sclf_d;
        scl_fall = ~sclf & sclf_d;
        sda_fall = ~sdaf & sdaf_d;
        sda_rise = sdaf & ~sdaf_d;
        start_c  = sda_fall & sclf;
        stop_c   = sda_rise & sclf;
    end

    // Read-data mux
    always_comb begin
        if (ptr[7:3] == 5'd0) begin
            case (ptr[2:0])
                3'd0: txbyte = r0;
                3'd1: txbyte = r1;
                3'd2: txbyte = r2;
                3'd3: txbyte = r3;
                3'd4: txbyte = reg4_i;
                3'd5: txbyte = reg5_i;
                3'd6: txbyte = reg6_i;
                default: txbyte = reg7_i;
            endcase
        end else begin
            txbyte = 8'h00;
        end
    end

    // Main protocol state machine
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            sda_o    <= 1'b1;
            ptr      <= 8'd0;
            r0       <= 8'd0;
            r1       <= 8'd0;
            r2       <= 8'd0;
            r3       <= 8'd0;
            sh       <= 8'd0;
            txsh     <= 8'd0;
            bitcnt   <= 4'd0;
            bdone    <= 1'b0;
            addrph   <= 1'b0;
            rd       <= 1'b0;
            ptr_next <= 1'b0;
            mack     <= 1'b1;
        end else if (start_c) begin
            state  <= S_RX;
            addrph <= 1'b1;
            bitcnt <= 4'd0;
            bdone  <= 1'b0;
            sda_o  <= 1'b1;
        end else if (stop_c) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
            bdone <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    // ignore everything until START
                end

                S_RX: begin
                    if (scl_rise) begin
                        sh <= {sh[6:0], sdaf};
                        if (bitcnt == 4'd7) begin
                            bitcnt <= 4'd0;
                            bdone  <= 1'b1;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                        end
                    end else if (scl_fall && bdone) begin
                        bdone <= 1'b0;
                        if (addrph) begin
                            addrph <= 1'b0;
                            if (sh[7:1] == 7'h3C) begin
                                rd       <= sh[0];
                                ptr_next <= ~sh[0];
                                sda_o    <= 1'b0;
                                state    <= S_ACKD;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_ACKD;
                            if (ptr_next) begin
                                ptr      <= sh;
                                ptr_next <= 1'b0;
                            end else begin
                                ptr <= ptr + 8'd1;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: r0 <= sh;
                                        2'd1: r1 <= sh;
                                        2'd2: r2 <= sh;
                                        default: r3 <= sh;
                                    endcase
                                end
                            end
                        end
                    end
                end

                S_ACKD: begin
                    if (scl_fall) begin
                        sda_o <= 1'b1;
                        if (rd) begin
                            bitcnt <= 4'd0;
                            sda_o  <= txbyte[7];
                            txsh   <= {txbyte[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                            state  <= S_TX;
                        end else begin
                            bitcnt <= 4'd0;
                            state  <= S_RX;
                        end
                    end
                end

                S_TX: begin
                    if (scl_rise) begin
                        bitcnt <= bitcnt + 4'd1;
                    end else if (scl_fall) begin
                        if (bitcnt == 4'd8) begin
                            sda_o <= 1'b1;
                            state <= S_ACKM;
                        end else begin
                            sda_o <= txsh[7];
                            txsh  <= {txsh[6:0], 1'b0};
                        end
                    end
                end

                S_ACKM: begin
                    if (scl_rise) begin
                        mack <= sdaf;
                    end else if (scl_fall) begin
                        if (!mack) begin
                            state  <= S_TX;
                            bitcnt <= 4'd0;
                            sda_o  <= txbyte[7];
                            txsh   <= {txbyte[6:0], 1'b0};
                            ptr    <= ptr + 8'd1;
                        end else begin
                            state <= S_IDLE;
                            sda_o <= 1'b1;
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

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

endmodule
