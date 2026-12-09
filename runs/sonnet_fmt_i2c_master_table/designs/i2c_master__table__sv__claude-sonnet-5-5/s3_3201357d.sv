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
        S_IDLE, S_HOLD, S_RS0, S_ST0, S_ST1,
        S_B0, S_B1, S_B2, S_B3,
        S_SP0, S_SP1, S_SP2, S_SP3
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr, sr;
    logic        rxack, busy, al, tip, if_r;
    logic [15:0] cnt;
    logic [3:0]  bitc;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        arb_chk;
    logic        scl_q, sda_q;

    logic        acc;
    logic        start_det, stop_det;
    logic        cnt_en, tick;
    logic        arb_lost, stop_lost;
    logic        active_nostop;
    logic [7:0]  rdata;
    logic        bit_sda, bit_chk;
    logic        idle_or_hold;

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        start_det = scl_i & scl_q & sda_q & ~sda_i;
        stop_det  = scl_i & scl_q & ~sda_q & sda_i;
        idle_or_hold = (state == S_IDLE) || (state == S_HOLD);

        case (state)
            S_ST0: cnt_en = scl_i & sda_i;
            S_ST1, S_B2, S_B3, S_SP2, S_SP3: cnt_en = scl_i;
            default: cnt_en = 1'b1;
        endcase
        tick = cnt_en && (cnt == 16'd0);

        active_nostop = (state == S_RS0) || (state == S_ST0) || (state == S_ST1) ||
                        (state == S_B0)  || (state == S_B1)  || (state == S_B2)  ||
                        (state == S_B3);
        arb_lost  = ((state == S_B2) || (state == S_B3)) && arb_chk && sda_o && scl_i && !sda_i;
        stop_lost = stop_det && active_nostop;

        if (cmd_wr) begin
            bit_sda = bitc[3] ? 1'b1 : sr[7];
            bit_chk = ~bitc[3];
        end else begin
            bit_sda = bitc[3] ? cmd_ack : 1'b1;
            bit_chk = bitc[3] & cmd_ack;
        end

        case (adr_i)
            3'd0: rdata = prer[7:0];
            3'd1: rdata = prer[15:8];
            3'd2: rdata = ctr;
            3'd3: rdata = rxr;
            3'd4: rdata = {rxack, busy, al, 3'b000, tip, if_r};
            default: rdata = 8'h00;
        endcase

        inta_o = if_r & ctr[6];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sr      <= 8'h00;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            if_r    <= 1'b0;
            cnt     <= 16'd0;
            bitc    <= 4'd0;
            cmd_sta <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            arb_chk <= 1'b0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            state   <= S_IDLE;
        end else begin
            scl_q <= scl_i;
            sda_q <= sda_i;
            ack_o <= acc;

            // ---------------- register bus ----------------
            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) if_r <= 1'b0;
                            if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4]) && idle_or_hold) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                if (dat_i[7]) al <= 1'b0;
                                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                                sr   <= txr;
                                bitc <= 4'd0;
                                cnt  <= prer;
                                if (dat_i[7]) begin
                                    if (state == S_HOLD) begin
                                        state <= S_RS0;
                                        sda_o <= 1'b1;
                                    end else begin
                                        state <= S_ST0;
                                        scl_o <= 1'b1;
                                        sda_o <= 1'b1;
                                    end
                                end else if (dat_i[5] | dat_i[4]) begin
                                    state <= S_B0;
                                    scl_o <= 1'b0;
                                end else begin
                                    state <= S_SP0;
                                    scl_o <= 1'b0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // ---------------- bit/command engine ----------------
            if (!idle_or_hold) begin
                if (!cnt_en || cnt == 16'd0) cnt <= prer;
                else cnt <= cnt - 16'd1;
            end

            case (state)
                S_RS0: begin
                    if (tick) begin
                        state <= S_ST0;
                        scl_o <= 1'b1;
                    end
                end
                S_ST0: begin
                    if (tick) begin
                        state <= S_ST1;
                        sda_o <= 1'b0;
                    end
                end
                S_ST1: begin
                    if (tick) begin
                        scl_o <= 1'b0;
                        bitc  <= 4'd0;
                        state <= (cmd_rd | cmd_wr) ? S_B0 : S_SP0;
                    end
                end
                S_B0: begin
                    if (tick) begin
                        state   <= S_B1;
                        sda_o   <= bit_sda;
                        arb_chk <= bit_chk;
                    end
                end
                S_B1: begin
                    if (tick) begin
                        state <= S_B2;
                        scl_o <= 1'b1;
                    end
                end
                S_B2: begin
                    if (tick) state <= S_B3;
                end
                S_B3: begin
                    if (tick) begin
                        scl_o <= 1'b0;
                        if (!bitc[3]) begin
                            sr    <= {sr[6:0], cmd_rd ? sda_i : 1'b0};
                            bitc  <= bitc + 4'd1;
                            state <= S_B0;
                        end else begin
                            if (cmd_wr) rxack <= sda_i;
                            if (cmd_rd) rxr   <= sr;
                            if (cmd_sto) begin
                                state <= S_SP0;
                            end else begin
                                state <= S_HOLD;
                                if_r  <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end
                    end
                end
                S_SP0: begin
                    if (tick) begin
                        state <= S_SP1;
                        sda_o <= 1'b0;
                    end
                end
                S_SP1: begin
                    if (tick) begin
                        state <= S_SP2;
                        scl_o <= 1'b1;
                    end
                end
                S_SP2: begin
                    if (tick) begin
                        state <= S_SP3;
                        sda_o <= 1'b1;
                    end
                end
                S_SP3: begin
                    if (tick) begin
                        state <= S_IDLE;
                        if_r  <= 1'b1;
                        tip   <= 1'b0;
                    end
                end
                default: ;
            endcase

            // ---------------- arbitration lost ----------------
            if (arb_lost || stop_lost) begin
                state   <= S_IDLE;
                scl_o   <= 1'b1;
                sda_o   <= 1'b1;
                tip     <= 1'b0;
                al      <= 1'b1;
                if_r    <= 1'b1;
                arb_chk <= 1'b0;
            end

            // ---------------- bus busy tracking ----------------
            if (start_det) busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;
        end
    end

endmodule
