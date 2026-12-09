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
        S_ST0,   // release sda (scl low for repeated start), wait
        S_ST1,   // release scl, wait for scl high, lines high
        S_ST2,   // sda low, scl high
        S_L0,    // scl low, hold
        S_L1,    // scl low, data set up
        S_H0,    // scl released, first half of high phase
        S_H1,    // second half of high phase, sample
        S_SPA,   // stop: scl low
        S_SPB,   // stop: sda low
        S_SPC,   // stop: scl high
        S_SPD    // stop: sda released
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        rxack, busy, al, tip, ifl;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [3:0]  bc;
    logic [16:0] cnt;
    logic        prev_scl, prev_sda;

    logic        acc;
    logic [7:0]  rdata;
    logic [16:0] ld;
    logic        wait_hi, run, zero;
    logic        start_det, stop_det;
    logic        chk, data_st, al_now;
    logic        nxt_sda;

    assign acc = cyc_i & stb_i & ~ack_o;
    assign ld  = {1'b0, prer} + 17'd1;

    always_comb begin
        wait_hi = (state == S_ST1) || (state == S_H0) || (state == S_H1) || (state == S_SPC);
        run     = !wait_hi || scl_i;
        zero    = (cnt == 17'd0);

        start_det = scl_i && prev_scl && prev_sda && !sda_i;
        stop_det  = scl_i && prev_scl && !prev_sda && sda_i;

        chk = (cmd_wr && (bc < 4'd8)) || (cmd_rd && (bc == 4'd8) && cmd_ack);
        data_st = (state == S_L0) || (state == S_L1) || (state == S_H0) || (state == S_H1);
        al_now = (data_st && stop_det) ||
                 (((state == S_H0) || (state == S_H1)) && scl_i && sda_o && !sda_i && chk);

        if (cmd_wr)
            nxt_sda = (bc < 4'd8) ? sh[7] : 1'b1;
        else
            nxt_sda = (bc < 4'd8) ? 1'b1 : cmd_ack;

        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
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
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            bc       <= 4'd0;
            cnt      <= 17'd0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            dat_o    <= 8'h00;
            ack_o    <= 1'b0;
            inta_o   <= 1'b0;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
        end else begin
            ack_o    <= acc;
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            inta_o   <= ifl & ien;

            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;

            // register access
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) ifl <= 1'b0;
                            if (en && (state == S_IDLE) && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                if (dat_i[7]) al <= 1'b0;
                                tip <= dat_i[5] | dat_i[4];
                                sh  <= txr;
                                bc  <= 4'd0;
                                cnt <= ld;
                                if (dat_i[7]) begin
                                    state <= S_ST0;
                                    sda_o <= 1'b1;
                                end else if (dat_i[5] || dat_i[4]) begin
                                    state <= S_L0;
                                    scl_o <= 1'b0;
                                end else begin
                                    state <= S_SPA;
                                    scl_o <= 1'b0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    dat_o <= rdata;
                end
            end

            // engine
            if (run && !zero && (state != S_IDLE))
                cnt <= cnt - 17'd1;

            case (state)
                S_IDLE: ;
                S_ST0: begin
                    if (zero) begin
                        scl_o <= 1'b1;
                        state <= S_ST1;
                        cnt   <= ld;
                    end
                end
                S_ST1: begin
                    if (run && zero) begin
                        sda_o <= 1'b0;
                        state <= S_ST2;
                        cnt   <= ld;
                    end
                end
                S_ST2: begin
                    if (zero) begin
                        scl_o <= 1'b0;
                        state <= S_L0;
                        cnt   <= ld;
                    end
                end
                S_L0: begin
                    if (zero) begin
                        sda_o <= nxt_sda;
                        state <= S_L1;
                        cnt   <= ld;
                    end
                end
                S_L1: begin
                    if (zero) begin
                        scl_o <= 1'b1;
                        state <= S_H0;
                        cnt   <= ld;
                    end
                end
                S_H0: begin
                    if (run && zero) begin
                        state <= S_H1;
                        cnt   <= ld;
                    end
                end
                S_H1: begin
                    if (run && zero) begin
                        if (cmd_wr) begin
                            if (bc == 4'd8) rxack <= sda_i;
                            else sh <= {sh[6:0], 1'b0};
                        end else if (bc != 4'd8) begin
                            sh <= {sh[6:0], sda_i};
                            if (bc == 4'd7) rxr <= {sh[6:0], sda_i};
                        end
                        scl_o <= 1'b0;
                        if (bc == 4'd8) begin
                            if (cmd_sto) begin
                                state <= S_SPA;
                                cnt   <= ld;
                            end else begin
                                state <= S_IDLE;
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end else begin
                            bc    <= bc + 4'd1;
                            state <= S_L0;
                            cnt   <= ld;
                        end
                    end
                end
                S_SPA: begin
                    if (zero) begin
                        sda_o <= 1'b0;
                        state <= S_SPB;
                        cnt   <= ld;
                    end
                end
                S_SPB: begin
                    if (zero) begin
                        scl_o <= 1'b1;
                        state <= S_SPC;
                        cnt   <= ld;
                    end
                end
                S_SPC: begin
                    if (run && zero) begin
                        sda_o <= 1'b1;
                        state <= S_SPD;
                        cnt   <= ld;
                    end
                end
                S_SPD: begin
                    if (zero) begin
                        state <= S_IDLE;
                        ifl   <= 1'b1;
                        tip   <= 1'b0;
                    end
                end
                default: state <= S_IDLE;
            endcase

            // arbitration loss overrides everything
            if (al_now) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= S_IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
