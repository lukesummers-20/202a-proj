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
        S_ST_PRE,
        S_ST_WAIT,
        S_ST_SDA,
        S_ST_SCL,
        S_BIT_A,
        S_BIT_B,
        S_BIT_B2,
        S_BIT_C,
        S_SP_SCL,
        S_SP_SDA,
        S_SP_SCLH,
        S_SP_REL
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sr;
    logic        rxack, busy, al, tip, if_;
    logic        held;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [16:0] cnt;
    logic [3:0]  bitcnt;
    logic        scl_prev, sda_prev;

    logic acc_new;
    logic stop_cond, start_cond;
    logic fin;
    logic bit_sda;
    logic arb_elig;
    logic lost_bit, lost_stop, lost;
    logic cmd_go;
    logic [7:0] rdata;

    assign acc_new    = cyc_i & stb_i & ~ack_o;
    assign stop_cond  = scl_i & scl_prev & ~sda_prev & sda_i;
    assign start_cond = scl_i & scl_prev & sda_prev & ~sda_i;
    assign fin        = cnt[16];

    assign cmd_go = acc_new & we_i & (adr_i == 3'd4) & en &
                    (dat_i[7:4] != 4'b0) & ((dat_i[6] | dat_i[5] | dat_i[4])) &
                    (state == S_IDLE);

    always_comb begin
        if (cmd_wr) bit_sda = (bitcnt == 4'd8) ? 1'b1 : sr[7];
        else        bit_sda = (bitcnt == 4'd8) ? cmd_ack : 1'b1;
    end

    assign arb_elig = (cmd_wr && (bitcnt < 4'd8)) ||
                      (cmd_rd && (bitcnt == 4'd8) && cmd_ack);

    assign lost_bit = ((state == S_BIT_B) || (state == S_BIT_B2)) &&
                      scl_i && sda_o && ~sda_i && arb_elig;

    assign lost_stop = stop_cond &&
                       ((state == S_BIT_A) || (state == S_BIT_B) ||
                        (state == S_BIT_B2) || (state == S_BIT_C));

    assign lost = lost_bit | lost_stop;

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b0, tip, if_};
            default: rdata = 8'h00;
        endcase
    end

    assign inta_o = if_ & ien;

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sr       <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            if_      <= 1'b0;
            held     <= 1'b0;
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            cnt      <= 17'd0;
            bitcnt   <= 4'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            ack_o    <= acc_new;
            scl_prev <= scl_i;
            sda_prev <= sda_i;

            // bus monitor
            if (start_cond) busy <= 1'b1;
            if (stop_cond)  busy <= 1'b0;

            // register reads
            if (acc_new & ~we_i) dat_o <= rdata;

            // register writes
            if (acc_new & we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) if_ <= 1'b0;
                    end
                    default: ;
                endcase
            end

            // state machine
            case (state)
                S_IDLE: begin
                    if (cmd_go) begin
                        cmd_sta <= dat_i[7];
                        cmd_sto <= dat_i[6];
                        cmd_rd  <= dat_i[5];
                        cmd_wr  <= dat_i[4];
                        cmd_ack <= dat_i[3];
                        sr      <= txr;
                        bitcnt  <= 4'd0;
                        cnt     <= {1'b0, prer};
                        tip     <= dat_i[5] | dat_i[4];
                        if (dat_i[7]) al <= 1'b0;
                        if (dat_i[5] | dat_i[4]) begin
                            if (held && dat_i[7]) begin
                                sda_o <= 1'b1;
                                state <= S_ST_PRE;
                            end else if (held) begin
                                sda_o <= dat_i[4] ? txr[7] : 1'b1;
                                state <= S_BIT_A;
                            end else begin
                                scl_o <= 1'b1;
                                sda_o <= 1'b1;
                                state <= S_ST_WAIT;
                            end
                        end else begin
                            // STOP only
                            if (held) begin
                                sda_o <= 1'b0;
                                state <= S_SP_SDA;
                            end else begin
                                scl_o <= 1'b0;
                                state <= S_SP_SCL;
                            end
                        end
                    end
                end

                S_ST_PRE: begin
                    if (fin) begin
                        scl_o <= 1'b1;
                        cnt   <= {1'b0, prer};
                        state <= S_ST_WAIT;
                    end else cnt <= cnt - 17'd1;
                end

                S_ST_WAIT: begin
                    if (scl_i && sda_i) begin
                        if (fin) begin
                            sda_o <= 1'b0;
                            held  <= 1'b1;
                            cnt   <= {1'b0, prer};
                            state <= S_ST_SDA;
                        end else cnt <= cnt - 17'd1;
                    end else begin
                        cnt <= {1'b0, prer};
                    end
                end

                S_ST_SDA: begin
                    if (fin) begin
                        scl_o <= 1'b0;
                        cnt   <= {1'b0, prer};
                        state <= S_ST_SCL;
                    end else cnt <= cnt - 17'd1;
                end

                S_ST_SCL: begin
                    if (fin) begin
                        cnt <= {1'b0, prer};
                        if (cmd_wr || cmd_rd) begin
                            sda_o <= cmd_wr ? sr[7] : 1'b1;
                            state <= S_BIT_A;
                        end else if (cmd_sto) begin
                            sda_o <= 1'b0;
                            state <= S_SP_SDA;
                        end else begin
                            state <= S_IDLE;
                            if_   <= 1'b1;
                            tip   <= 1'b0;
                        end
                    end else cnt <= cnt - 17'd1;
                end

                S_BIT_A: begin
                    if (fin) begin
                        scl_o <= 1'b1;
                        cnt   <= {1'b0, prer};
                        state <= S_BIT_B;
                    end else cnt <= cnt - 17'd1;
                end

                S_BIT_B: begin
                    if (scl_i) begin
                        if (fin) begin
                            cnt   <= {1'b0, prer};
                            state <= S_BIT_B2;
                        end else cnt <= cnt - 17'd1;
                    end
                end

                S_BIT_B2: begin
                    if (fin) begin
                        if (bitcnt < 4'd8) sr <= {sr[6:0], sda_i};
                        if (cmd_rd && bitcnt == 4'd7) rxr <= {sr[6:0], sda_i};
                        if (cmd_wr && bitcnt == 4'd8) rxack <= sda_i;
                        bitcnt <= bitcnt + 4'd1;
                        scl_o  <= 1'b0;
                        cnt    <= {1'b0, prer};
                        state  <= S_BIT_C;
                    end else cnt <= cnt - 17'd1;
                end

                S_BIT_C: begin
                    if (fin) begin
                        cnt <= {1'b0, prer};
                        if (bitcnt == 4'd9) begin
                            if (cmd_sto) begin
                                sda_o <= 1'b0;
                                state <= S_SP_SDA;
                            end else begin
                                state <= S_IDLE;
                                if_   <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end else begin
                            sda_o <= bit_sda;
                            state <= S_BIT_A;
                        end
                    end else cnt <= cnt - 17'd1;
                end

                S_SP_SCL: begin
                    if (fin) begin
                        sda_o <= 1'b0;
                        cnt   <= {1'b0, prer};
                        state <= S_SP_SDA;
                    end else cnt <= cnt - 17'd1;
                end

                S_SP_SDA: begin
                    if (fin) begin
                        scl_o <= 1'b1;
                        cnt   <= {1'b0, prer};
                        state <= S_SP_SCLH;
                    end else cnt <= cnt - 17'd1;
                end

                S_SP_SCLH: begin
                    if (scl_i) begin
                        if (fin) begin
                            sda_o <= 1'b1;
                            cnt   <= {1'b0, prer};
                            state <= S_SP_REL;
                        end else cnt <= cnt - 17'd1;
                    end
                end

                S_SP_REL: begin
                    if (fin) begin
                        held  <= 1'b0;
                        state <= S_IDLE;
                        if_   <= 1'b1;
                        tip   <= 1'b0;
                    end else cnt <= cnt - 17'd1;
                end

                default: state <= S_IDLE;
            endcase

            // arbitration lost overrides everything
            if (lost) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_   <= 1'b1;
            end
        end
    end

endmodule
