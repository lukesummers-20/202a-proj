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
        IDLE, ST0, ST1, ST2, ST3,
        BB, BB2, BH, BA,
        SPP, SPA, SPB, SPC, SPD
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        rxack, busy, al, tip, ifl, hold;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        scl_prev, sda_prev;

    logic        acc, wr_cr, go;
    logic        stop_det, start_det;
    logic        recv, chk_state, done;
    logic        al_arb, al_stop;
    logic [7:0]  rdval;
    logic [3:0]  nb;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign wr_cr     = acc & we_i & (adr_i == 3'd4);
    assign go        = wr_cr & en & (dat_i[6] | dat_i[5] | dat_i[4]) & (state == IDLE);
    assign stop_det  = scl_i & scl_prev & sda_i & ~sda_prev;
    assign start_det = scl_i & scl_prev & ~sda_i & sda_prev;
    assign recv      = (cmd_rd && (bitcnt < 4'd8)) || (cmd_wr && (bitcnt == 4'd8));
    assign done      = (cnt == 16'd0);
    assign nb        = bitcnt + 4'd1;

    always_comb begin
        chk_state = (state == ST0) || (state == ST1) || (state == ST2) || (state == ST3) ||
                    (state == BB)  || (state == BB2) || (state == BH)  || (state == BA);
        al_arb  = (state == BH) && scl_i && !sda_i && sda_o && !recv;
        al_stop = chk_state && stop_det;
    end

    always_comb begin
        case (adr_i)
            3'd0:    rdval = prer[7:0];
            3'd1:    rdval = prer[15:8];
            3'd2:    rdval = {en, ien, 6'b0};
            3'd3:    rdval = rxr;
            3'd4:    rdval = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdval = 8'h00;
        endcase
    end

    always_comb begin
        inta_o = ifl & ien;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sh       <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            ifl      <= 1'b0;
            hold     <= 1'b0;
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            bitcnt   <= 4'd0;
            cnt      <= 16'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            ack_o    <= acc;

            if (acc && !we_i) dat_o <= rdval;

            // BUSY tracking
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: if (dat_i[0]) ifl <= 1'b0;
                    default: ;
                endcase
            end

            // state machine
            case (state)
                IDLE: begin
                    if (go) begin
                        cmd_sta <= dat_i[7];
                        cmd_sto <= dat_i[6];
                        cmd_rd  <= dat_i[5];
                        cmd_wr  <= dat_i[4];
                        cmd_ack <= dat_i[3];
                        sh      <= txr;
                        bitcnt  <= 4'd0;
                        cnt     <= prer;
                        if (dat_i[7]) al <= 1'b0;
                        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                        if (dat_i[7]) begin
                            state <= ST0;
                            sda_o <= 1'b1;
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= BB;
                            scl_o <= 1'b0;
                            sda_o <= dat_i[4] ? txr[7] : 1'b1;
                        end else if (hold) begin
                            state <= SPA;
                            sda_o <= 1'b0;
                        end else begin
                            state <= SPP;
                            scl_o <= 1'b0;
                        end
                    end
                end

                ST0: begin
                    if (done) begin
                        scl_o <= 1'b1;
                        state <= ST1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                ST1: begin
                    if (!scl_i) cnt <= prer;
                    else if (done) begin
                        sda_o <= 1'b0;
                        state <= ST2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                ST2: begin
                    if (done) begin
                        scl_o <= 1'b0;
                        state <= ST3;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                ST3: begin
                    if (done) begin
                        cnt <= prer;
                        if (cmd_wr | cmd_rd) begin
                            state  <= BB;
                            bitcnt <= 4'd0;
                            sda_o  <= cmd_wr ? sh[7] : 1'b1;
                        end else if (cmd_sto) begin
                            state <= SPA;
                            sda_o <= 1'b0;
                        end else begin
                            state <= IDLE;
                            hold  <= 1'b1;
                            tip   <= 1'b0;
                            ifl   <= 1'b1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                BB: begin
                    if (done) begin
                        state <= BB2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                BB2: begin
                    if (done) begin
                        scl_o <= 1'b1;
                        state <= BH;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                BH: begin
                    if (!scl_i) cnt <= prer;
                    else if (done) begin
                        scl_o <= 1'b0;
                        state <= BA;
                        cnt   <= prer;
                        if (bitcnt < 4'd8) sh <= {sh[6:0], sda_i};
                        if (bitcnt == 4'd8 && cmd_wr) rxack <= sda_i;
                    end else cnt <= cnt - 16'd1;
                end

                BA: begin
                    if (done) begin
                        cnt <= prer;
                        if (bitcnt == 4'd8) begin
                            if (cmd_sto) begin
                                state <= SPA;
                                sda_o <= 1'b0;
                            end else begin
                                state <= IDLE;
                                sda_o <= 1'b1;
                                hold  <= 1'b1;
                                tip   <= 1'b0;
                                ifl   <= 1'b1;
                                if (cmd_rd) rxr <= sh;
                            end
                        end else begin
                            bitcnt <= nb;
                            state  <= BB;
                            if (nb == 4'd8) sda_o <= cmd_wr ? 1'b1 : cmd_ack;
                            else            sda_o <= cmd_wr ? sh[7] : 1'b1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                SPP: begin
                    if (done) begin
                        sda_o <= 1'b0;
                        state <= SPA;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                SPA: begin
                    if (done) begin
                        state <= SPB;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                SPB: begin
                    if (done) begin
                        scl_o <= 1'b1;
                        state <= SPC;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                SPC: begin
                    if (!scl_i) cnt <= prer;
                    else if (done) begin
                        sda_o <= 1'b1;
                        state <= SPD;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                SPD: begin
                    if (done) begin
                        state <= IDLE;
                        hold  <= 1'b0;
                        tip   <= 1'b0;
                        ifl   <= 1'b1;
                        if (cmd_rd) rxr <= sh;
                    end else cnt <= cnt - 16'd1;
                end

                default: state <= IDLE;
            endcase

            // arbitration loss overrides
            if (al_arb || al_stop) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
                hold  <= 1'b0;
            end
        end
    end

endmodule
