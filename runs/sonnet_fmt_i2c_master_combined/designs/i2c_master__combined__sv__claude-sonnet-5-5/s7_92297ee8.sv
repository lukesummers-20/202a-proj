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
        S_IDLE, S_REL_SDA, S_REL_SCL, S_START, S_L0, S_L1,
        S_H0, S_H1, S_HOLD, S_STOP_A, S_STOP_B, S_STOP_C
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        rxack, busy, al, tip, ifl;
    logic        held;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        scl_q, sda_q;

    logic       acc, cr_wr, cmd_valid;
    logic       in_cmd, start_det, stop_det, arb_ctx, arb1, arb2, al_ev;
    logic       nextbit;
    logic [7:0] rdmux;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign cr_wr     = acc & we_i & (adr_i == 3'd4);
    assign cmd_valid = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]);

    assign inta_o = ifl & ien;

    always_comb begin
        in_cmd = (state == S_REL_SDA) || (state == S_REL_SCL) || (state == S_START) ||
                 (state == S_L0) || (state == S_L1) || (state == S_H0) ||
                 (state == S_H1) || (state == S_HOLD);
        start_det = scl_i & scl_q & sda_q & ~sda_i;
        stop_det  = scl_i & scl_q & ~sda_q & sda_i;
        arb_ctx   = (c_wr & ~bitcnt[3]) | (c_rd & bitcnt[3] & c_ack);
        arb1      = ((state == S_H0) || (state == S_H1)) & scl_i & sda_o & ~sda_i & arb_ctx;
        arb2      = in_cmd & stop_det;
        al_ev     = en & (arb1 | arb2);
        nextbit   = c_wr ? (bitcnt[3] | sh[7]) : (~bitcnt[3] | c_ack);
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {en, ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            prer   <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sh     <= 8'h00;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            ifl    <= 1'b0;
            held   <= 1'b0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            bitcnt <= 4'd0;
            cnt    <= 16'd0;
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= acc;
            scl_q <= scl_i;
            sda_q <= sda_i;
            if (acc) dat_o <= rdmux;

            // register writes
            if (acc & we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    default: ;
                endcase
            end

            // bus-driven BUSY
            if (start_det) busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // IACK
            if (cr_wr && dat_i[0]) ifl <= 1'b0;

            // core
            if (!en) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
            end else if (al_ev) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (cmd_valid) begin
                            c_rd   <= dat_i[5];
                            c_wr   <= dat_i[4];
                            c_sto  <= dat_i[6];
                            c_ack  <= dat_i[3];
                            sh     <= txr;
                            bitcnt <= 4'd0;
                            cnt    <= prer;
                            tip    <= dat_i[5] | dat_i[4];
                            if (dat_i[7]) al <= 1'b0;
                            if (dat_i[5] | dat_i[4]) begin
                                if (dat_i[7] || !held) begin
                                    if (held) begin
                                        state <= S_REL_SDA;
                                        sda_o <= 1'b1;
                                    end else begin
                                        state <= S_REL_SCL;
                                    end
                                end else begin
                                    state <= S_L0;
                                end
                            end else begin
                                state <= S_STOP_A;
                                scl_o <= 1'b0;
                                sda_o <= 1'b0;
                            end
                        end
                    end

                    S_REL_SDA: begin
                        if (cnt == 16'd0) begin
                            state <= S_REL_SCL;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_REL_SCL: begin
                        if (!(scl_i & (held | sda_i))) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            state <= S_START;
                            sda_o <= 1'b0;
                            held  <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_START: begin
                        if (cnt == 16'd0) begin
                            state <= S_L0;
                            scl_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L0: begin
                        if (cnt == 16'd0) begin
                            state <= S_L1;
                            sda_o <= nextbit;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L1: begin
                        if (cnt == 16'd0) begin
                            state <= S_H0;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_H0, S_H1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt != 16'd0) cnt <= cnt - 16'd1;
                        else begin
                            cnt <= prer;
                            if (state == S_H0) begin
                                state <= S_H1;
                            end else begin
                                scl_o  <= 1'b0;
                                bitcnt <= bitcnt + 4'd1;
                                if (c_wr) begin
                                    if (bitcnt[3]) rxack <= sda_i;
                                    else sh <= {sh[6:0], 1'b0};
                                end else if (!bitcnt[3]) begin
                                    sh <= {sh[6:0], sda_i};
                                end
                                if (bitcnt[3]) begin
                                    if (c_sto) state <= S_HOLD;
                                    else begin
                                        state <= S_IDLE;
                                        ifl   <= 1'b1;
                                        tip   <= 1'b0;
                                        if (c_rd) rxr <= sh;
                                    end
                                end else begin
                                    state <= S_L0;
                                end
                            end
                        end
                    end

                    S_HOLD: begin
                        if (cnt == 16'd0) begin
                            state <= S_STOP_A;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STOP_A: begin
                        if (cnt == 16'd0) begin
                            state <= S_STOP_B;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STOP_B: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt != 16'd0) cnt <= cnt - 16'd1;
                        else begin
                            state <= S_STOP_C;
                            sda_o <= 1'b1;
                            cnt   <= prer;
                        end
                    end

                    S_STOP_C: begin
                        if (cnt == 16'd0) begin
                            state <= S_IDLE;
                            held  <= 1'b0;
                            ifl   <= 1'b1;
                            tip   <= 1'b0;
                            if (c_rd) rxr <= sh;
                        end else cnt <= cnt - 16'd1;
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
