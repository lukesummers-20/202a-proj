module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);

    typedef enum logic [3:0] {
        S_IDLE, S_HELD, S_RSA, S_RSB, S_STA, S_STB,
        S_BA, S_BB, S_BC, S_BD, S_SPA, S_SPB, S_SPC
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr, sh, rsh;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack, pend;
    logic        if_r, tip, al, busy, rxack;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        scl_r, sda_r;
    logic        sclp, sdap;

    logic        start_det, stop_det, tick, act, arb_en, arb_lost, al_ev;
    logic [7:0]  sr;

    always_comb begin
        scl_o = scl_r;
        sda_o = sda_r;
        sr    = {rxack, busy, al, 3'b000, tip, if_r};
        start_det = sclp & scl_i & sdap & ~sda_i;
        stop_det  = sclp & scl_i & ~sdap & sda_i;
        tick      = (cnt == 16'd0);
        act = (state == S_RSA) || (state == S_RSB) || (state == S_STA) ||
              (state == S_STB) || (state == S_BA)  || (state == S_BB)  ||
              (state == S_BC);
        arb_en   = sda_r & ((c_wr & (bitcnt < 4'd8)) | (c_rd & (bitcnt == 4'd8)));
        arb_lost = ((state == S_BB) || (state == S_BC)) & arb_en & scl_i & ~sda_i;
        al_ev    = act & (arb_lost | stop_det);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sh     <= 8'h00;
            rsh    <= 8'h00;
            c_sta  <= 1'b0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            pend   <= 1'b0;
            if_r   <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            cnt    <= 16'd0;
            bitcnt <= 4'd0;
            scl_r  <= 1'b1;
            sda_r  <= 1'b1;
            sclp   <= 1'b1;
            sdap   <= 1'b1;
            dat_o  <= 8'h00;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            sclp   <= scl_i;
            sdap   <= sda_i;
            ack_o  <= cyc_i & stb_i & ~ack_o;
            inta_o <= if_r & ctr[6];

            // bus monitor
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register read
            if (cyc_i & stb_i & ~ack_o) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= ctr;
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= sr;
                    default: dat_o <= 8'h00;
                endcase
            end

            // register write (takes effect on the edge where ack_o = 1)
            if (cyc_i & stb_i & we_i & ack_o) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                    3'd3: txr        <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) if_r <= 1'b0;
                        if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            c_sta <= dat_i[7];
                            c_sto <= dat_i[6];
                            c_rd  <= dat_i[5];
                            c_wr  <= dat_i[4];
                            c_ack <= dat_i[3];
                            pend  <= 1'b1;
                            if (dat_i[7]) al <= 1'b0;
                            if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                        end
                    end
                    default: ;
                endcase
            end

            // core state machine
            if (!ctr[7]) begin
                state <= S_IDLE;
                scl_r <= 1'b1;
                sda_r <= 1'b1;
                pend  <= 1'b0;
            end else if (al_ev) begin
                state <= S_IDLE;
                scl_r <= 1'b1;
                sda_r <= 1'b1;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
                pend  <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (pend) begin
                            pend <= 1'b0;
                            cnt  <= prer;
                            if (c_sta) begin
                                state <= S_RSB;
                            end else if (c_wr | c_rd) begin
                                bitcnt <= 4'd0;
                                sh     <= txr;
                                sda_r  <= c_wr ? txr[7] : 1'b1;
                                scl_r  <= 1'b0;
                                state  <= S_BA;
                            end else begin
                                scl_r <= 1'b0;
                                sda_r <= 1'b0;
                                state <= S_SPA;
                            end
                        end
                    end

                    S_HELD: begin
                        if (pend) begin
                            pend <= 1'b0;
                            cnt  <= prer;
                            if (c_sta) begin
                                sda_r <= 1'b1;
                                state <= S_RSA;
                            end else if (c_wr | c_rd) begin
                                bitcnt <= 4'd0;
                                sh     <= txr;
                                sda_r  <= c_wr ? txr[7] : 1'b1;
                                scl_r  <= 1'b0;
                                state  <= S_BA;
                            end else begin
                                sda_r <= 1'b0;
                                state <= S_SPA;
                            end
                        end
                    end

                    S_RSA: begin
                        if (tick) begin
                            scl_r <= 1'b1;
                            state <= S_RSB;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_RSB: begin
                        if (!scl_i) cnt <= prer;
                        else if (tick) begin
                            sda_r <= 1'b0;
                            state <= S_STA;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STA: begin
                        if (tick) begin
                            scl_r <= 1'b0;
                            state <= S_STB;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STB: begin
                        if (tick) begin
                            cnt <= prer;
                            if (c_wr | c_rd) begin
                                bitcnt <= 4'd0;
                                sh     <= txr;
                                sda_r  <= c_wr ? txr[7] : 1'b1;
                                state  <= S_BA;
                            end else begin
                                state <= S_HELD;
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_BA: begin
                        if (tick) begin
                            scl_r <= 1'b1;
                            state <= S_BB;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_BB: begin
                        if (!scl_i) cnt <= prer;
                        else if (tick) begin
                            state <= S_BC;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_BC: begin
                        if (tick) begin
                            scl_r <= 1'b0;
                            state <= S_BD;
                            cnt   <= prer;
                            if (bitcnt < 4'd8) begin
                                if (c_rd) rsh <= {rsh[6:0], sda_i};
                            end else begin
                                if (c_wr) rxack <= sda_i;
                                if (!c_sto) begin
                                    if_r <= 1'b1;
                                    tip  <= 1'b0;
                                    if (c_rd) rxr <= rsh;
                                end
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_BD: begin
                        if (tick) begin
                            cnt <= prer;
                            if (bitcnt == 4'd8) begin
                                if (c_sto) begin
                                    sda_r <= 1'b0;
                                    state <= S_SPA;
                                end else begin
                                    state <= S_HELD;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                                sh     <= {sh[6:0], 1'b0};
                                if (c_wr)
                                    sda_r <= (bitcnt == 4'd7) ? 1'b1 : sh[6];
                                else
                                    sda_r <= (bitcnt == 4'd7) ? c_ack : 1'b1;
                                state <= S_BA;
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SPA: begin
                        if (tick) begin
                            scl_r <= 1'b1;
                            state <= S_SPB;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SPB: begin
                        if (!scl_i) cnt <= prer;
                        else if (tick) begin
                            sda_r <= 1'b1;
                            if_r  <= 1'b1;
                            tip   <= 1'b0;
                            if (c_rd) rxr <= rsh;
                            state <= S_SPC;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SPC: begin
                        if (tick) state <= S_IDLE;
                        else cnt <= cnt - 16'd1;
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
