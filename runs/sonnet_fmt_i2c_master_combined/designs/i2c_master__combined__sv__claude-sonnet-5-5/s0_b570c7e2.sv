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
        S_IDLE, S_SA0, S_SA1, S_SA2, S_L1, S_SETB, S_L2,
        S_H1, S_H2, S_STP0, S_STP1, S_STP3
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        ctr_en, ctr_ien;
    logic [7:0]  txr, rxr, sh;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        tip, ifl, al, rxack, busy, held;
    logic [3:0]  bitcnt;
    logic [15:0] tmr;
    logic        scl_p, sda_p;

    logic acc, cr_go, start_det, stop_det, arb_lost, al_ev, bit_val;
    logic [7:0] sr, rdmux;

    assign acc = cyc_i & stb_i & ~ack_o;
    assign cr_go = acc & we_i & (adr_i == 3'd4) & ctr_en & (dat_i[6] | dat_i[5] | dat_i[4]);

    assign start_det = scl_i & scl_p & sda_p & ~sda_i;
    assign stop_det  = scl_i & scl_p & ~sda_p & sda_i;

    assign sr = {rxack, busy, al, 3'b000, tip, ifl};
    // note: bit 1 = TIP, bit 0 = IF; rebuilt precisely below
    always_comb begin
        sr = 8'h00;
        sr[7] = rxack;
        sr[6] = busy;
        sr[5] = al;
        sr[1] = tip;
        sr[0] = ifl;
    end

    always_comb begin
        case (adr_i)
            3'd0: rdmux = prer[7:0];
            3'd1: rdmux = prer[15:8];
            3'd2: rdmux = {ctr_en, ctr_ien, 6'b000000};
            3'd3: rdmux = rxr;
            3'd4: rdmux = sr;
            default: rdmux = 8'h00;
        endcase
    end

    always_comb begin
        if (cmd_wr)
            bit_val = (bitcnt < 4'd8) ? txr[~bitcnt[2:0]] : 1'b1;
        else
            bit_val = (bitcnt < 4'd8) ? 1'b1 : cmd_ack;
    end

    assign arb_lost = ((state == S_H1) || (state == S_H2)) && scl_i && sda_o && !sda_i &&
                      ((cmd_wr && (bitcnt < 4'd8)) || (cmd_rd && (bitcnt == 4'd8)));

    assign al_ev = arb_lost ||
                   (stop_det && ((state == S_H1) || (state == S_H2) ||
                                 (state == S_SA1) || (state == S_SA2)));

    assign inta_o = ifl & ctr_ien;

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            prer    <= 16'hFFFF;
            ctr_en  <= 1'b0;
            ctr_ien <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sh      <= 8'h00;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            al      <= 1'b0;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            held    <= 1'b0;
            bitcnt  <= 4'd0;
            tmr     <= 16'd0;
            scl_p   <= 1'b1;
            sda_p   <= 1'b1;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            scl_p <= scl_i;
            sda_p <= sda_i;
            ack_o <= acc;
            busy  <= (busy | start_det) & ~stop_det;

            if (acc && !we_i) dat_o <= rdmux;

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin ctr_en <= dat_i[7]; ctr_ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: if (dat_i[0]) ifl <= 1'b0;
                    default: ;
                endcase
            end

            // core FSM
            case (state)
                S_IDLE: begin
                    if (cr_go) begin
                        cmd_sto <= dat_i[6];
                        cmd_rd  <= dat_i[5];
                        cmd_wr  <= dat_i[4];
                        cmd_ack <= dat_i[3];
                        bitcnt  <= 4'd0;
                        tmr     <= prer;
                        tip     <= dat_i[5] | dat_i[4];
                        if (dat_i[7]) begin
                            al    <= 1'b0;
                            sda_o <= 1'b1;
                            state <= S_SA0;
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= S_SETB;
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_STP0;
                        end
                    end
                end

                S_SA0: begin
                    if (tmr == 16'd0) begin
                        scl_o <= 1'b1;
                        tmr   <= prer;
                        state <= S_SA1;
                    end else tmr <= tmr - 16'd1;
                end

                S_SA1: begin
                    if (!scl_i) tmr <= prer;
                    else if (tmr == 16'd0) begin
                        sda_o <= 1'b0;
                        tmr   <= prer;
                        state <= S_SA2;
                    end else tmr <= tmr - 16'd1;
                end

                S_SA2: begin
                    if (tmr == 16'd0) begin
                        scl_o <= 1'b0;
                        tmr   <= prer;
                        state <= S_L1;
                    end else tmr <= tmr - 16'd1;
                end

                S_L1: begin
                    if (tmr == 16'd0) begin
                        if (bitcnt == 4'd9) begin
                            if (cmd_rd) rxr <= sh;
                            if (cmd_sto) begin
                                sda_o <= 1'b0;
                                tmr   <= prer;
                                state <= S_STP0;
                            end else begin
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                                held  <= 1'b1;
                                state <= S_IDLE;
                            end
                        end else begin
                            state <= S_SETB;
                        end
                    end else tmr <= tmr - 16'd1;
                end

                S_SETB: begin
                    sda_o <= bit_val;
                    tmr   <= prer;
                    state <= S_L2;
                end

                S_L2: begin
                    if (tmr == 16'd0) begin
                        scl_o <= 1'b1;
                        tmr   <= prer;
                        state <= S_H1;
                    end else tmr <= tmr - 16'd1;
                end

                S_H1: begin
                    if (!scl_i) tmr <= prer;
                    else if (tmr == 16'd0) begin
                        if (cmd_rd && (bitcnt < 4'd8)) sh <= {sh[6:0], sda_i};
                        if (cmd_wr && (bitcnt == 4'd8)) rxack <= sda_i;
                        tmr   <= prer;
                        state <= S_H2;
                    end else tmr <= tmr - 16'd1;
                end

                S_H2: begin
                    if (tmr == 16'd0) begin
                        scl_o  <= 1'b0;
                        bitcnt <= bitcnt + 4'd1;
                        tmr    <= prer;
                        state  <= S_L1;
                    end else tmr <= tmr - 16'd1;
                end

                S_STP0: begin
                    if (tmr == 16'd0) begin
                        scl_o <= 1'b1;
                        tmr   <= prer;
                        state <= S_STP1;
                    end else tmr <= tmr - 16'd1;
                end

                S_STP1: begin
                    if (!scl_i) tmr <= prer;
                    else if (tmr == 16'd0) begin
                        sda_o <= 1'b1;
                        state <= S_STP3;
                    end else tmr <= tmr - 16'd1;
                end

                S_STP3: begin
                    ifl   <= 1'b1;
                    tip   <= 1'b0;
                    held  <= 1'b0;
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase

            // arbitration lost overrides
            if (al_ev) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                al    <= 1'b1;
                ifl   <= 1'b1;
                tip   <= 1'b0;
                held  <= 1'b0;
            end
        end
    end

endmodule
