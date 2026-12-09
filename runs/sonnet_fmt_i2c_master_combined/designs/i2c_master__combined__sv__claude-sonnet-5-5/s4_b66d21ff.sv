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
        S_REP,
        S_STSETUP,
        S_STHOLD,
        S_L1,
        S_L2,
        S_H1,
        S_H2,
        S_STP_L1,
        S_STP_L2,
        S_STP_H1,
        S_STP_H2
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr, txsr, rxsr;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [3:0]  bitcnt;
    logic [16:0] cnt;
    logic        hold, tip, if_r, al, busy, rxack;
    logic        scl_q, sda_q;

    logic        acc, cr_wr, cmd_go;
    logic [16:0] ld;
    logic        tmo;
    logic        start_det, stop_det;
    logic        nextbit, sending1;
    logic        in_stp, al_ev;
    logic [7:0]  rdata;

    always_comb begin
        acc    = cyc_i & stb_i & ~ack_o;
        cr_wr  = acc & we_i & (adr_i == 3'd4);
        cmd_go = cr_wr & ctr[7] & (|dat_i[6:4]) & (state == S_IDLE);
        ld     = {1'b0, prer} + 17'd1;
        tmo    = (cnt == 17'd0);
        start_det = scl_i & scl_q & ~sda_i & sda_q;
        stop_det  = scl_i & scl_q & sda_i & ~sda_q;
        if (cmd_wr)
            nextbit = (bitcnt < 4'd8) ? txsr[~bitcnt[2:0]] : 1'b1;
        else
            nextbit = (bitcnt < 4'd8) ? 1'b1 : cmd_ack;
        sending1 = (cmd_wr & (bitcnt < 4'd8)) | (cmd_rd & (bitcnt == 4'd8));
        in_stp   = (state == S_STP_L1) | (state == S_STP_L2) |
                   (state == S_STP_H1) | (state == S_STP_H2);
        al_ev    = (((state == S_H1) | (state == S_H2)) & scl_i & ~sda_i & sda_o & sending1) |
                   (stop_det & (state != S_IDLE) & ~in_stp);
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = ctr;
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b000, tip, if_r};
            default: rdata = 8'h00;
        endcase
        inta_o = if_r & ctr[6];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            txsr    <= 8'h00;
            rxsr    <= 8'h00;
            cmd_sta <= 1'b0;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            bitcnt  <= 4'd0;
            cnt     <= 17'd0;
            hold    <= 1'b0;
            tip     <= 1'b0;
            if_r    <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            scl_q   <= scl_i;
            sda_q   <= sda_i;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            scl_q <= scl_i;
            sda_q <= sda_i;
            ack_o <= cyc_i & stb_i & ~ack_o;

            if (start_det) busy <= 1'b1;
            if (stop_det)  busy <= 1'b0;

            // register bus
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b0};
                        3'd3: txr        <= dat_i;
                        default: ;
                    endcase
                end else begin
                    dat_o <= rdata;
                end
            end

            if (cr_wr & dat_i[0]) if_r <= 1'b0;

            // command start
            if (cmd_go) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                txsr    <= txr;
                bitcnt  <= 4'd0;
                cnt     <= ld;
                tip     <= dat_i[5] | dat_i[4];
                if (dat_i[7]) begin
                    al <= 1'b0;
                    if (hold) begin
                        state <= S_REP;
                        sda_o <= 1'b1;
                    end else begin
                        state <= S_STSETUP;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= S_L1;
                    scl_o <= 1'b0;
                end else begin
                    if (hold) state <= S_STP_L1;
                    else      if_r  <= 1'b1;
                end
            end

            // state machine
            case (state)
                S_IDLE: ;
                S_REP: begin
                    if (tmo) begin
                        scl_o <= 1'b1;
                        state <= S_STSETUP;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_STSETUP: begin
                    if (scl_i & sda_i) begin
                        if (tmo) begin
                            sda_o <= 1'b0;
                            state <= S_STHOLD;
                            cnt   <= ld;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ld;
                end
                S_STHOLD: begin
                    if (tmo) begin
                        scl_o <= 1'b0;
                        hold  <= 1'b1;
                        state <= S_L1;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_L1: begin
                    if (tmo) begin
                        sda_o <= nextbit;
                        state <= S_L2;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_L2: begin
                    if (tmo) begin
                        scl_o <= 1'b1;
                        state <= S_H1;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_H1: begin
                    if (scl_i) begin
                        if (tmo) begin
                            state <= S_H2;
                            cnt   <= ld;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ld;
                end
                S_H2: begin
                    if (scl_i) begin
                        if (tmo) begin
                            if (cmd_rd && bitcnt < 4'd8) rxsr  <= {rxsr[6:0], sda_i};
                            if (cmd_wr && bitcnt == 4'd8) rxack <= sda_i;
                            if (cmd_rd && bitcnt == 4'd8) rxr   <= rxsr;
                            scl_o <= 1'b0;
                            cnt   <= ld;
                            if (bitcnt == 4'd8) begin
                                if (cmd_sto) begin
                                    state <= S_STP_L1;
                                end else begin
                                    state <= S_IDLE;
                                    tip   <= 1'b0;
                                    if_r  <= 1'b1;
                                end
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                                state  <= S_L1;
                            end
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ld;
                end
                S_STP_L1: begin
                    if (tmo) begin
                        sda_o <= 1'b0;
                        state <= S_STP_L2;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_STP_L2: begin
                    if (tmo) begin
                        scl_o <= 1'b1;
                        state <= S_STP_H1;
                        cnt   <= ld;
                    end else cnt <= cnt - 17'd1;
                end
                S_STP_H1: begin
                    if (scl_i) begin
                        if (tmo) begin
                            sda_o <= 1'b1;
                            state <= S_STP_H2;
                            cnt   <= ld;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ld;
                end
                S_STP_H2: begin
                    if (tmo) begin
                        state <= S_IDLE;
                        hold  <= 1'b0;
                        tip   <= 1'b0;
                        if_r  <= 1'b1;
                    end else cnt <= cnt - 17'd1;
                end
                default: state <= S_IDLE;
            endcase

            // arbitration lost overrides everything
            if (al_ev) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= S_IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
                hold  <= 1'b0;
            end
        end
    end

endmodule
