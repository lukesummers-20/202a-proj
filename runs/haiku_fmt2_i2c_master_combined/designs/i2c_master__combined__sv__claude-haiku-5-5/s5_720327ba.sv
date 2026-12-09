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
        S_IDLE, S_STA_A, S_STA_B, S_STA_C, S_STA_D,
        S_BL0, S_BL1, S_BH0, S_BH1,
        S_STO_0, S_STO_A, S_STO_B, S_STO_C
    } state_t;

    state_t      state;
    logic [15:0] prer;
    logic [15:0] cnt;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sh;
    logic [3:0]  bitcnt;
    logic        l_sta, l_sto, l_rd, l_wr, l_ack;
    logic        holding, sda_r, tip, al, irq_f, rxack, busy;
    logic        prev_scl, prev_sda;
    logic [7:0]  rmux;

    logic is_hi, in_sto, adv_ok, done, tx_bit, chk, start_seen, stop_seen;

    assign is_hi  = (state == S_BH0) || (state == S_BH1) || (state == S_STA_B) ||
                    (state == S_STA_C) || (state == S_STO_B) || (state == S_STO_C);
    assign in_sto = (state == S_STO_0) || (state == S_STO_A) ||
                    (state == S_STO_B) || (state == S_STO_C);
    assign adv_ok = is_hi ? scl_i : 1'b1;
    assign done   = adv_ok && (cnt == prer);
    assign tx_bit = l_wr ? ((bitcnt == 4'd8) ? 1'b1 : sh[7])
                         : ((bitcnt == 4'd8) ? l_ack : 1'b1);
    assign chk    = sda_r && ((l_wr && (bitcnt != 4'd8)) || (l_rd && (bitcnt == 4'd8)));
    assign start_seen = scl_i && prev_scl && prev_sda && !sda_i;
    assign stop_seen  = scl_i && prev_scl && !prev_sda && sda_i;

    assign inta_o = irq_f & ctr[6];

    // Line drive, derived from the state and the data register
    always_comb begin
        case (state)
            S_IDLE:  begin scl_o = ~holding; sda_o = holding ? sda_r : 1'b1; end
            S_STA_A: begin scl_o = ~holding; sda_o = 1'b1; end
            S_STA_B: begin scl_o = 1'b1;     sda_o = 1'b1; end
            S_STA_C: begin scl_o = 1'b1;     sda_o = 1'b0; end
            S_STA_D: begin scl_o = 1'b0;     sda_o = 1'b0; end
            S_BL0:   begin scl_o = 1'b0;     sda_o = sda_r; end
            S_BL1:   begin scl_o = 1'b0;     sda_o = sda_r; end
            S_BH0:   begin scl_o = 1'b1;     sda_o = sda_r; end
            S_BH1:   begin scl_o = 1'b1;     sda_o = sda_r; end
            S_STO_0: begin scl_o = 1'b0;     sda_o = sda_r; end
            S_STO_A: begin scl_o = 1'b0;     sda_o = 1'b0; end
            S_STO_B: begin scl_o = 1'b1;     sda_o = 1'b0; end
            S_STO_C: begin scl_o = 1'b1;     sda_o = 1'b1; end
            default: begin scl_o = 1'b1;     sda_o = 1'b1; end
        endcase
    end

    // Register read mux
    always_comb begin
        case (adr_i)
            3'd0:    rmux = prer[7:0];
            3'd1:    rmux = prer[15:8];
            3'd2:    rmux = ctr;
            3'd3:    rmux = rxr;
            3'd4:    rmux = {rxack, busy, al, 3'b000, tip, irq_f};
            default: rmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            prer     <= 16'hFFFF;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sh       <= 8'h00;
            bitcnt   <= 4'd0;
            cnt      <= 16'd0;
            l_sta    <= 1'b0;
            l_sto    <= 1'b0;
            l_rd     <= 1'b0;
            l_wr     <= 1'b0;
            l_ack    <= 1'b0;
            holding  <= 1'b0;
            sda_r    <= 1'b1;
            tip      <= 1'b0;
            al       <= 1'b0;
            irq_f    <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            ack_o    <= 1'b0;
            prev_scl <= scl_i;
            prev_sda <= sda_i;

            if (start_seen)     busy <= 1'b1;
            else if (stop_seen) busy <= 1'b0;

            // bit timing counter: counts only while a high phase is allowed to advance
            if (state == S_IDLE || done) cnt <= 16'd0;
            else if (adv_ok)             cnt <= cnt + 16'd1;

            // register bus access
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                dat_o <= rmux;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) irq_f <= 1'b0;
                            if (ctr[7] && (state == S_IDLE) && (dat_i[5] || dat_i[4] || dat_i[6])) begin
                                l_sta <= dat_i[7];
                                l_sto <= dat_i[6];
                                l_rd  <= dat_i[5];
                                l_wr  <= dat_i[4];
                                l_ack <= dat_i[3];
                                if (dat_i[7])           al  <= 1'b0;
                                if (dat_i[5] || dat_i[4]) tip <= 1'b1;
                                sh     <= txr;
                                bitcnt <= 4'd0;
                                if (!holding) sda_r <= 1'b1;
                                if (dat_i[7])                 state <= S_STA_A;
                                else if (dat_i[5] || dat_i[4]) state <= S_BL0;
                                else                          state <= S_STO_0;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // command sequencer
            if (state != S_IDLE) begin
                if (!in_sto && stop_seen) begin
                    // arbitration lost: release and abandon
                    state   <= S_IDLE;
                    holding <= 1'b0;
                    tip     <= 1'b0;
                    al      <= 1'b1;
                    irq_f   <= 1'b1;
                    sda_r   <= 1'b1;
                end else begin
                    case (state)
                        S_STA_A: if (done) state <= S_STA_B;
                        S_STA_B: if (done) state <= S_STA_C;
                        S_STA_C: if (done) begin
                            sda_r <= 1'b0;
                            state <= S_STA_D;
                        end
                        S_STA_D: if (done) begin
                            bitcnt <= 4'd0;
                            if (l_wr || l_rd) state <= S_BL0;
                            else if (l_sto)   state <= S_STO_0;
                            else begin
                                state   <= S_IDLE;
                                holding <= 1'b1;
                                tip     <= 1'b0;
                                irq_f   <= 1'b1;
                            end
                        end
                        S_BL0: if (done) begin
                            sda_r <= tx_bit;
                            state <= S_BL1;
                        end
                        S_BL1: if (done) state <= S_BH0;
                        S_BH0: if (done) state <= S_BH1;
                        S_BH1: if (done) begin
                            if (chk && !sda_i) begin
                                state   <= S_IDLE;
                                holding <= 1'b0;
                                tip     <= 1'b0;
                                al      <= 1'b1;
                                irq_f   <= 1'b1;
                                sda_r   <= 1'b1;
                            end else if (bitcnt != 4'd8) begin
                                sh     <= {sh[6:0], (l_rd ? sda_i : 1'b0)};
                                bitcnt <= bitcnt + 4'd1;
                                state  <= S_BL0;
                            end else begin
                                if (l_wr) rxack <= sda_i;
                                if (l_rd) rxr   <= sh;
                                if (l_sto) state <= S_STO_0;
                                else begin
                                    state   <= S_IDLE;
                                    holding <= 1'b1;
                                    tip     <= 1'b0;
                                    irq_f   <= 1'b1;
                                end
                            end
                        end
                        S_STO_0: if (done) state <= S_STO_A;
                        S_STO_A: if (done) state <= S_STO_B;
                        S_STO_B: if (done) state <= S_STO_C;
                        S_STO_C: if (done) begin
                            state   <= S_IDLE;
                            holding <= 1'b0;
                            tip     <= 1'b0;
                            irq_f   <= 1'b1;
                        end
                        default: state <= S_IDLE;
                    endcase
                end
            end
        end
    end

endmodule
