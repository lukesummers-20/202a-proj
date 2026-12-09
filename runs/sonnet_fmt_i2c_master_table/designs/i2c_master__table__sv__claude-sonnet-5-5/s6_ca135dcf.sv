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
        S_IDLE, S_WAITC, S_DISP, S_RS0, S_STA_A, S_STA_B, S_STA_C,
        S_Q1, S_Q2, S_Q3, S_HOLD, S_STP_A, S_STP_B, S_STP_C
    } state_t;

    state_t state;

    logic [15:0] prer, cnt;
    logic        en, ien;
    logic [7:0]  txr, rxr, sr;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        rxack, busy, al, tip, ifl;
    logic [3:0]  bitcnt;
    logic        scl_r, sda_r, scl_prev, sda_prev, holding, smp, ack_r;

    logic        cnt_zero, dbit, chk_en, stop_seen, start_seen, al_det;
    logic        acc, cr_wr, cmd_valid;
    logic [7:0]  rdmux;

    assign scl_o  = scl_r;
    assign sda_o  = sda_r;
    assign ack_o  = ack_r;
    assign inta_o = ifl & ien;

    assign cnt_zero = (cnt == 16'd0);

    always_comb begin
        if (cmd_wr)
            dbit = (bitcnt == 4'd8) ? 1'b1 : sr[7];
        else if (cmd_rd)
            dbit = (bitcnt == 4'd8) ? cmd_ack : 1'b1;
        else
            dbit = 1'b1;
    end

    assign chk_en = (cmd_wr && (bitcnt < 4'd8)) ||
                    (cmd_rd && (bitcnt == 4'd8) && cmd_ack);

    assign start_seen = scl_i & scl_prev & ~sda_i &  sda_prev;
    assign stop_seen  = scl_i & scl_prev &  sda_i & ~sda_prev;

    assign al_det = ((state == S_Q2) || (state == S_Q3)) &&
                    ((chk_en && scl_i && sda_r && !sda_i) || stop_seen);

    assign acc       = cyc_i & stb_i & ~ack_r;
    assign cr_wr     = acc & we_i & (adr_i == 3'd4);
    assign cmd_valid = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]) &
                       ((state == S_IDLE) || (state == S_WAITC));

    always_comb begin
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
            state    <= S_IDLE;
            prer     <= 16'hFFFF;
            cnt      <= 16'd0;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sr       <= 8'h00;
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            ifl      <= 1'b0;
            bitcnt   <= 4'd0;
            scl_r    <= 1'b1;
            sda_r    <= 1'b1;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            holding  <= 1'b0;
            smp      <= 1'b0;
            ack_r    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            ack_r    <= acc;

            if (start_seen)     busy <= 1'b1;
            else if (stop_seen) busy <= 1'b0;

            if (acc && !we_i) dat_o <= rdmux;

            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin
                        en  <= dat_i[7];
                        ien <= dat_i[6];
                    end
                    3'd3: txr <= dat_i;
                    default: ;
                endcase
            end

            if (cr_wr && dat_i[0]) ifl <= 1'b0;

            case (state)
                S_IDLE, S_WAITC: begin
                    if (!en) begin
                        scl_r   <= 1'b1;
                        sda_r   <= 1'b1;
                        holding <= 1'b0;
                        state   <= S_IDLE;
                    end
                end

                S_DISP: begin
                    cnt <= prer;
                    if (cmd_rd || cmd_wr) begin
                        if (cmd_sta || !holding) begin
                            if (holding) begin
                                sda_r <= 1'b1;
                                state <= S_RS0;
                            end else begin
                                state <= S_STA_A;
                            end
                        end else begin
                            sda_r <= dbit;
                            state <= S_Q1;
                        end
                    end else begin
                        scl_r  <= 1'b0;
                        bitcnt <= 4'd9;
                        state  <= S_HOLD;
                    end
                end

                S_RS0: begin
                    if (cnt_zero) begin
                        scl_r <= 1'b1;
                        cnt   <= prer;
                        state <= S_STA_A;
                    end else cnt <= cnt - 16'd1;
                end

                S_STA_A: begin
                    if (!(scl_i && sda_i)) cnt <= prer;
                    else if (cnt_zero) begin
                        sda_r   <= 1'b0;
                        holding <= 1'b1;
                        cnt     <= prer;
                        state   <= S_STA_B;
                    end else cnt <= cnt - 16'd1;
                end

                S_STA_B: begin
                    if (cnt_zero) begin
                        scl_r <= 1'b0;
                        cnt   <= prer;
                        state <= S_STA_C;
                    end else cnt <= cnt - 16'd1;
                end

                S_STA_C: begin
                    if (cnt_zero) begin
                        sda_r <= dbit;
                        cnt   <= prer;
                        state <= S_Q1;
                    end else cnt <= cnt - 16'd1;
                end

                S_Q1: begin
                    if (cnt_zero) begin
                        scl_r <= 1'b1;
                        cnt   <= prer;
                        state <= S_Q2;
                    end else cnt <= cnt - 16'd1;
                end

                S_Q2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_zero) begin
                        smp   <= sda_i;
                        cnt   <= prer;
                        state <= S_Q3;
                    end else cnt <= cnt - 16'd1;
                end

                S_Q3: begin
                    if (cnt_zero) begin
                        scl_r  <= 1'b0;
                        cnt    <= prer;
                        state  <= S_HOLD;
                        bitcnt <= bitcnt + 4'd1;
                        sr     <= {sr[6:0], cmd_rd & smp};
                        if (cmd_rd && bitcnt == 4'd7) rxr   <= {sr[6:0], smp};
                        if (cmd_wr && bitcnt == 4'd8) rxack <= smp;
                    end else cnt <= cnt - 16'd1;
                end

                S_HOLD: begin
                    if (cnt_zero) begin
                        if (bitcnt == 4'd9) begin
                            if (cmd_sto) begin
                                sda_r <= 1'b0;
                                cnt   <= prer;
                                state <= S_STP_A;
                            end else begin
                                state <= S_WAITC;
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end else begin
                            sda_r <= dbit;
                            cnt   <= prer;
                            state <= S_Q1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_STP_A: begin
                    if (cnt_zero) begin
                        scl_r <= 1'b1;
                        cnt   <= prer;
                        state <= S_STP_B;
                    end else cnt <= cnt - 16'd1;
                end

                S_STP_B: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_zero) begin
                        sda_r <= 1'b1;
                        cnt   <= prer;
                        state <= S_STP_C;
                    end else cnt <= cnt - 16'd1;
                end

                S_STP_C: begin
                    if (cnt_zero) begin
                        state   <= S_IDLE;
                        holding <= 1'b0;
                        ifl     <= 1'b1;
                        tip     <= 1'b0;
                    end else cnt <= cnt - 16'd1;
                end

                default: state <= S_IDLE;
            endcase

            if (cmd_valid) begin
                cmd_sta <= dat_i[7];
                cmd_sto <= dat_i[6];
                cmd_rd  <= dat_i[5];
                cmd_wr  <= dat_i[4];
                cmd_ack <= dat_i[3];
                tip     <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al <= 1'b0;
                sr      <= txr;
                bitcnt  <= 4'd0;
                state   <= S_DISP;
            end

            if (al_det) begin
                scl_r   <= 1'b1;
                sda_r   <= 1'b1;
                state   <= S_IDLE;
                holding <= 1'b0;
                al      <= 1'b1;
                ifl     <= 1'b1;
                tip     <= 1'b0;
            end
        end
    end

endmodule
