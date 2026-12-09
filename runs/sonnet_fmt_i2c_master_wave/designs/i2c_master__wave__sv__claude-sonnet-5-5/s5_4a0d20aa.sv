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

    typedef enum logic [3:0] {IDLE, S1, S2, S3, BL1, BL2, BH1, BH2, P0, P1, P2} state_t;
    state_t state;

    logic [15:0] prer, cnt;
    logic [7:0]  ctr, txr, rxr, tx, sh;
    logic        cmd_sta, cmd_wr, cmd_rd, cmd_sto, cmd_ack;
    logic [3:0]  bitcnt;
    logic        if_f, tip, al, busy, rxack;
    logic        scl_q, sda_q;
    logic        access;
    logic        start_det, stop_det, arb_chk, arb_lost, stop_al, al_ev;

    always_comb begin
        access    = cyc_i & stb_i & ~ack_o;
        start_det = scl_i & scl_q & sda_q & ~sda_i;
        stop_det  = scl_i & scl_q & ~sda_q & sda_i;
        arb_chk   = (cmd_wr && (bitcnt != 4'd8)) || (cmd_rd && (bitcnt == 4'd8));
        arb_lost  = ((state == BH1) || (state == BH2)) && arb_chk && sda_o && scl_i && !sda_i;
        stop_al   = stop_det && (state != IDLE) && (state != P0) && (state != P1) && (state != P2);
        al_ev     = arb_lost || stop_al;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            prer    <= 16'hFFFF;
            cnt     <= 16'h0000;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            tx      <= 8'h00;
            sh      <= 8'h00;
            cmd_sta <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_ack <= 1'b0;
            bitcnt  <= 4'd0;
            if_f    <= 1'b0;
            tip     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            inta_o  <= 1'b0;
        end else begin
            scl_q  <= scl_i;
            sda_q  <= sda_i;
            ack_o  <= access;
            inta_o <= if_f & ctr[6];

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (access) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b0};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) if_f <= 1'b0;
                            if (ctr[7] && (dat_i[6:4] != 3'b000) && (state == IDLE)) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                bitcnt  <= 4'd0;
                                tx      <= txr;
                                cnt     <= prer;
                                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                                if (dat_i[7]) begin
                                    al    <= 1'b0;
                                    sda_o <= 1'b1;
                                    state <= S1;
                                end else if (dat_i[5] | dat_i[4]) begin
                                    scl_o <= 1'b0;
                                    state <= BL1;
                                end else begin
                                    if (scl_o) begin
                                        scl_o <= 1'b0;
                                        state <= P0;
                                    end else begin
                                        sda_o <= 1'b0;
                                        state <= P1;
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
                        3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, if_f};
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // core state machine
            case (state)
                IDLE: ;
                S1: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= S2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S2: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            sda_o <= 1'b0;
                            state <= S3;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                S3: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        state <= BL1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BL1: begin
                    if (cnt == 16'd0) begin
                        if (bitcnt == 4'd8) sda_o <= cmd_wr ? 1'b1 : cmd_ack;
                        else                sda_o <= cmd_wr ? tx[7] : 1'b1;
                        state <= BL2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BL2: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= BH1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                BH1: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            state <= BH2;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                BH2: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            scl_o <= 1'b0;
                            if (bitcnt == 4'd8) begin
                                if (cmd_wr) rxack <= sda_i;
                                if (cmd_sto) begin
                                    state <= P0;
                                    cnt   <= prer;
                                end else begin
                                    if_f  <= 1'b1;
                                    tip   <= 1'b0;
                                    state <= IDLE;
                                    if (cmd_rd) rxr <= sh;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                                if (cmd_wr) tx <= {tx[6:0], 1'b0};
                                else        sh <= {sh[6:0], sda_i};
                                state <= BL1;
                                cnt   <= prer;
                            end
                        end else cnt <= cnt - 16'd1;
                    end
                end
                P0: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b0;
                        state <= P1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                P1: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= P2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                P2: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            sda_o <= 1'b1;
                            if_f  <= 1'b1;
                            tip   <= 1'b0;
                            state <= IDLE;
                            if (cmd_rd) rxr <= sh;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                default: state <= IDLE;
            endcase

            // arbitration lost overrides everything
            if (al_ev) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_f  <= 1'b1;
            end
        end
    end

endmodule
