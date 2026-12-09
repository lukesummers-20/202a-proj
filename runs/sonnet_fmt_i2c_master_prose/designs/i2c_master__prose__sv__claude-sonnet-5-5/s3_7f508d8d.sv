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
        S_IDLE,
        S_STA_A, S_STA_BW, S_STA_BC, S_STA_C, S_STA_D,
        S_B1, S_B2, S_B3W, S_B3A, S_B3B,
        S_STP_0, S_STP_A, S_STP_BW, S_STP_BC, S_STP_C
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr, shreg;
    logic [16:0] cnt;
    logic [3:0]  bitcnt;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        held, tip, ifl, al, rxack, busy;
    logic        scl_q, sda_q;

    logic        acc, tdone, start_det, stop_det, in_stp, chk, arb_lost, al_ev;
    logic        sda_nxt;
    logic [7:0]  sr;
    logic [16:0] prer_p2;

    always_comb begin
        acc       = cyc_i && stb_i && !ack_o;
        tdone     = (cnt == 17'd0);
        start_det = scl_i && scl_q && sda_q && !sda_i;
        stop_det  = scl_i && scl_q && !sda_q && sda_i;
        in_stp    = (state == S_STP_0) || (state == S_STP_A) || (state == S_STP_BW) ||
                    (state == S_STP_BC) || (state == S_STP_C);
        chk       = ((bitcnt < 4'd8) && cmd_wr) || ((bitcnt == 4'd8) && cmd_rd && cmd_ack);
        arb_lost  = ((state == S_B3A) || (state == S_B3B)) && chk && sda_o && scl_i && !sda_i;
        al_ev     = (state != S_IDLE) && ((stop_det && !in_stp) || arb_lost);
        prer_p2   = {1'b0, prer} + 17'd2;
        sr        = {rxack, busy, al, 3'b000, tip, ifl};
        inta_o    = ifl && ctr[6];
        if (bitcnt < 4'd8) sda_nxt = cmd_rd ? 1'b1 : shreg[7];
        else               sda_nxt = cmd_rd ? cmd_ack : 1'b1;
    end

    always_ff @(posedge clk) begin
        scl_q <= scl_i;
        sda_q <= sda_i;
        if (rst) begin
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            state   <= S_IDLE;
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            cnt     <= 17'd0;
            bitcnt  <= 4'd0;
            cmd_sta <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            held    <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            al      <= 1'b0;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            ack_o <= acc;

            if (cnt != 17'd0) cnt <= cnt - 17'd1;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // ---------------- register access ----------------
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) ifl <= 1'b0;
                            if ((dat_i[5] || dat_i[4] || dat_i[6]) && ctr[7] && (state == S_IDLE)) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                shreg   <= txr;
                                bitcnt  <= 4'd0;
                                tip     <= dat_i[5] || dat_i[4];
                                if (dat_i[7]) begin
                                    al    <= 1'b0;
                                    state <= S_STA_A;
                                    sda_o <= 1'b1;
                                    cnt   <= {1'b0, prer};
                                end else if (dat_i[5] || dat_i[4]) begin
                                    if (held) begin
                                        state <= S_B2;
                                        sda_o <= dat_i[5] ? 1'b1 : txr[7];
                                        cnt   <= prer_p2;
                                    end else begin
                                        state <= S_B1;
                                        scl_o <= 1'b0;
                                        cnt   <= {1'b0, prer};
                                    end
                                end else begin
                                    if (held) begin
                                        state <= S_STP_A;
                                        sda_o <= 1'b0;
                                        cnt   <= prer_p2;
                                    end else begin
                                        state <= S_STP_0;
                                        scl_o <= 1'b0;
                                        cnt   <= {1'b0, prer};
                                    end
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= ctr;
                        3'd3: dat_o <= rxr;
                        3'd4: dat_o <= sr;
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // ---------------- core FSM ----------------
            if (!ctr[7]) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
            end else if (al_ev) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                state <= S_IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: ;

                    S_STA_A: if (tdone) begin
                        scl_o <= 1'b1;
                        state <= S_STA_BW;
                    end
                    S_STA_BW: if (scl_i) begin
                        state <= S_STA_BC;
                        cnt   <= {1'b0, prer};
                    end
                    S_STA_BC: if (tdone) begin
                        sda_o <= 1'b0;
                        state <= S_STA_C;
                        cnt   <= prer_p2;
                    end
                    S_STA_C: if (tdone) begin
                        scl_o <= 1'b0;
                        held  <= 1'b1;
                        state <= S_STA_D;
                        cnt   <= {1'b0, prer};
                    end
                    S_STA_D: if (tdone) begin
                        if (cmd_rd || cmd_wr) begin
                            state <= S_B2;
                            sda_o <= sda_nxt;
                            cnt   <= prer_p2;
                        end else if (cmd_sto) begin
                            state <= S_STP_A;
                            sda_o <= 1'b0;
                            cnt   <= prer_p2;
                        end else begin
                            state <= S_IDLE;
                            tip   <= 1'b0;
                            ifl   <= 1'b1;
                        end
                    end

                    S_B1: if (tdone) begin
                        if (bitcnt == 4'd9) begin
                            if (cmd_sto) begin
                                sda_o <= 1'b0;
                                state <= S_STP_A;
                                cnt   <= prer_p2;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                                tip   <= 1'b0;
                                ifl   <= 1'b1;
                            end
                        end else begin
                            state <= S_B2;
                            sda_o <= sda_nxt;
                            cnt   <= prer_p2;
                        end
                    end
                    S_B2: if (tdone) begin
                        scl_o <= 1'b1;
                        state <= S_B3W;
                    end
                    S_B3W: if (scl_i) begin
                        state <= S_B3A;
                        cnt   <= {1'b0, prer};
                    end
                    S_B3A: if (tdone) begin
                        state <= S_B3B;
                        cnt   <= {1'b0, prer};
                    end
                    S_B3B: if (tdone) begin
                        shreg <= {shreg[6:0], sda_i};
                        if (bitcnt == 4'd7 && cmd_rd) rxr   <= {shreg[6:0], sda_i};
                        if (bitcnt == 4'd8 && cmd_wr) rxack <= sda_i;
                        bitcnt <= bitcnt + 4'd1;
                        scl_o  <= 1'b0;
                        state  <= S_B1;
                        cnt    <= {1'b0, prer};
                    end

                    S_STP_0: if (tdone) begin
                        sda_o <= 1'b0;
                        state <= S_STP_A;
                        cnt   <= prer_p2;
                    end
                    S_STP_A: if (tdone) begin
                        scl_o <= 1'b1;
                        state <= S_STP_BW;
                    end
                    S_STP_BW: if (scl_i) begin
                        state <= S_STP_BC;
                        cnt   <= {1'b0, prer};
                    end
                    S_STP_BC: if (tdone) begin
                        sda_o <= 1'b1;
                        state <= S_STP_C;
                        cnt   <= {1'b0, prer};
                    end
                    S_STP_C: if (tdone) begin
                        state <= S_IDLE;
                        held  <= 1'b0;
                        tip   <= 1'b0;
                        ifl   <= 1'b1;
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
