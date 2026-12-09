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
        IDLE, ST0, ST1, ST1H, ST2,
        B0, B1, B2, B3, ENDH,
        SPA, SPB, SPC, SPCH, SPD
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr, rxr, sh;
    logic        if_r, tip, al, busy, rxack;
    logic        c_wr, c_rd, c_sto, c_ack;
    logic        held;
    logic [3:0]  bitcnt;
    logic [16:0] cnt;
    logic        sda_d, scl_d;

    logic [16:0] prer17, two_p;
    assign prer17 = {1'b0, prer};
    assign two_p  = {prer, 1'b1};

    logic acc, cr_wr, cmd_go;
    assign acc   = cyc_i & stb_i & ~ack_o;
    assign cr_wr = acc & we_i & (adr_i == 3'd4);
    assign cmd_go = cr_wr & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]) & (state == IDLE);

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = ctr;
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b000, tip, if_r};
            default: rdata = 8'h00;
        endcase
    end

    logic start_det, stop_det;
    assign start_det = scl_i & scl_d & sda_d & ~sda_i;
    assign stop_det  = scl_i & scl_d & ~sda_d & sda_i;

    logic nb;
    always_comb begin
        if (c_wr) nb = (bitcnt == 4'd8) ? 1'b1 : sh[7];
        else      nb = (bitcnt == 4'd8) ? c_ack : 1'b1;
    end

    logic chk_en, active_nonsp, al_stop, al_arb;
    always_comb begin
        chk_en = (c_wr && bitcnt < 4'd8) || (c_rd && bitcnt == 4'd8 && c_ack);
        active_nonsp = !(state == IDLE || state == SPA || state == SPB ||
                         state == SPC || state == SPCH || state == SPD);
        al_stop = active_nonsp & stop_det;
        al_arb  = (state == B2 || state == B3) && chk_en && scl_i && sda_o && !sda_i;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= IDLE;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sh     <= 8'h00;
            if_r   <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            c_wr   <= 1'b0;
            c_rd   <= 1'b0;
            c_sto  <= 1'b0;
            c_ack  <= 1'b0;
            held   <= 1'b0;
            bitcnt <= 4'd0;
            cnt    <= 17'd0;
            sda_d  <= 1'b1;
            scl_d  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= cyc_i & stb_i & ~ack_o;
            inta_o <= if_r & ctr[6];
            sda_d  <= sda_i;
            scl_d  <= scl_i;
            if (cnt != 17'd0) cnt <= cnt - 17'd1;

            // register bus
            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= dat_i;
                        3'd3: txr        <= dat_i;
                        default: ;
                    endcase
                end
            end
            if (cr_wr && dat_i[0]) if_r <= 1'b0;

            // bus START/STOP tracking
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // FSM
            case (state)
                IDLE: begin
                    if (cmd_go) begin
                        c_wr   <= dat_i[4];
                        c_rd   <= dat_i[5];
                        c_sto  <= dat_i[6];
                        c_ack  <= dat_i[3];
                        sh     <= txr;
                        tip    <= dat_i[4] | dat_i[5];
                        bitcnt <= 4'd0;
                        cnt    <= prer17;
                        if (dat_i[7]) al <= 1'b0;
                        if (dat_i[7] && (dat_i[4] | dat_i[5])) begin
                            sda_o <= 1'b1;
                            state <= ST0;
                        end else if (dat_i[4] | dat_i[5]) begin
                            scl_o <= 1'b0;
                            held  <= 1'b1;
                            state <= B0;
                        end else if (held) begin
                            sda_o <= 1'b0;
                            state <= SPB;
                        end else begin
                            scl_o <= 1'b0;
                            state <= SPA;
                        end
                    end
                end
                ST0: if (cnt == 17'd0) begin
                    scl_o <= 1'b1;
                    state <= ST1;
                end
                ST1: if (scl_i) begin
                    cnt   <= prer17;
                    state <= ST1H;
                end
                ST1H: if (cnt == 17'd0) begin
                    sda_o <= 1'b0;
                    cnt   <= prer17;
                    state <= ST2;
                end
                ST2: if (cnt == 17'd0) begin
                    scl_o  <= 1'b0;
                    held   <= 1'b1;
                    cnt    <= prer17;
                    bitcnt <= 4'd0;
                    state  <= B0;
                end
                B0: if (cnt == 17'd0) begin
                    sda_o <= nb;
                    cnt   <= prer17;
                    state <= B1;
                end
                B1: if (cnt == 17'd0) begin
                    scl_o <= 1'b1;
                    state <= B2;
                end
                B2: if (scl_i) begin
                    cnt   <= two_p;
                    state <= B3;
                end
                B3: if (cnt == 17'd0) begin
                    if (bitcnt < 4'd8) begin
                        if (c_wr) sh <= {sh[6:0], 1'b0};
                        else      sh <= {sh[6:0], sda_i};
                    end else begin
                        if (c_wr) rxack <= sda_i;
                        else      rxr   <= sh;
                    end
                    scl_o  <= 1'b0;
                    cnt    <= prer17;
                    bitcnt <= bitcnt + 4'd1;
                    state  <= (bitcnt == 4'd8) ? ENDH : B0;
                end
                ENDH: if (cnt == 17'd0) begin
                    if (c_sto) begin
                        sda_o <= 1'b0;
                        cnt   <= prer17;
                        state <= SPB;
                    end else begin
                        tip   <= 1'b0;
                        if_r  <= 1'b1;
                        state <= IDLE;
                    end
                end
                SPA: if (cnt == 17'd0) begin
                    sda_o <= 1'b0;
                    cnt   <= prer17;
                    state <= SPB;
                end
                SPB: if (cnt == 17'd0) begin
                    scl_o <= 1'b1;
                    state <= SPC;
                end
                SPC: if (scl_i) begin
                    cnt   <= prer17;
                    state <= SPCH;
                end
                SPCH: if (cnt == 17'd0) begin
                    sda_o <= 1'b1;
                    cnt   <= prer17;
                    state <= SPD;
                end
                SPD: if (cnt == 17'd0) begin
                    tip   <= 1'b0;
                    if_r  <= 1'b1;
                    held  <= 1'b0;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase

            // arbitration lost
            if (al_stop || al_arb) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
                held  <= 1'b0;
            end
        end
    end

endmodule
