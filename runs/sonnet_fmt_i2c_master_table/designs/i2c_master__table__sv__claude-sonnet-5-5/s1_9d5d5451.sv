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
        IDLE, RS0, S_REL_W, S_REL, S_DOWN,
        B_LOW, B_SET1, B_SET2, B_HWAIT, B_HIGH,
        P_A, P_B_W, P_B, P_C
    } state_t;

    state_t state;

    // registers
    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, if_r;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack, cmd_start;
    logic        held;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic [7:0]  tsh, rsh;
    logic        scl_d, sda_d;

    logic access, do_op;
    assign access = cyc_i & stb_i;
    assign do_op  = access & ~ack_o;

    assign inta_o = if_r & ien;

    // bus condition detection
    logic start_det, stop_det;
    assign start_det = scl_i & scl_d & ~sda_i &  sda_d;
    assign stop_det  = scl_i & scl_d &  sda_i & ~sda_d;

    // read mux
    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b0, tip, if_r};
            default: rdata = 8'h00;
        endcase
    end

    // arbitration detection
    logic chk, arb_cond, stop_active, al_now;
    always_comb begin
        chk = (cmd_wr && (bitcnt < 4'd8)) ||
              (cmd_rd && (bitcnt == 4'd8) && cmd_ack);
        arb_cond = scl_i & sda_o & ~sda_i & chk;
        stop_active = (state != IDLE) && (state != P_A) && (state != P_B_W) &&
                      (state != P_B)  && (state != P_C);
        al_now = (arb_cond && (state == B_HWAIT || state == B_HIGH)) ||
                 (stop_det && stop_active);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state     <= IDLE;
            prer      <= 16'hFFFF;
            en        <= 1'b0;
            ien       <= 1'b0;
            txr       <= 8'h00;
            rxr       <= 8'h00;
            rxack     <= 1'b0;
            busy      <= 1'b0;
            al        <= 1'b0;
            tip       <= 1'b0;
            if_r      <= 1'b0;
            cmd_sta   <= 1'b0;
            cmd_sto   <= 1'b0;
            cmd_rd    <= 1'b0;
            cmd_wr    <= 1'b0;
            cmd_ack   <= 1'b0;
            cmd_start <= 1'b0;
            held      <= 1'b0;
            cnt       <= 16'hFFFF;
            bitcnt    <= 4'd0;
            tsh       <= 8'h00;
            rsh       <= 8'h00;
            scl_d     <= 1'b1;
            sda_d     <= 1'b1;
            scl_o     <= 1'b1;
            sda_o     <= 1'b1;
            ack_o     <= 1'b0;
            dat_o     <= 8'h00;
        end else begin
            scl_d <= scl_i;
            sda_d <= sda_i;
            ack_o <= do_op;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            if (cnt != 16'd0) cnt <= cnt - 16'd1;

            // register bus
            if (do_op) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) if_r <= 1'b0;
                            if (en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                                cmd_sta   <= dat_i[7];
                                cmd_sto   <= dat_i[6];
                                cmd_rd    <= dat_i[5];
                                cmd_wr    <= dat_i[4];
                                cmd_ack   <= dat_i[3];
                                cmd_start <= 1'b1;
                                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                                if (dat_i[7]) al <= 1'b0;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // engine
            case (state)
                IDLE: begin
                    if (cmd_start) begin
                        cmd_start <= 1'b0;
                        tsh <= txr;
                        cnt <= prer;
                        if (cmd_rd | cmd_wr) begin
                            bitcnt <= 4'd0;
                            if (!held) begin
                                state <= S_REL_W;
                            end else if (cmd_sta) begin
                                state <= RS0;
                                sda_o <= 1'b1;
                            end else begin
                                state <= B_SET1;
                                sda_o <= cmd_wr ? txr[7] : 1'b1;
                            end
                        end else begin
                            bitcnt <= 4'd9;
                            scl_o  <= 1'b0;
                            state  <= B_LOW;
                        end
                    end
                end

                RS0: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= S_REL_W;
                    end
                end

                S_REL_W: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= S_REL;
                    end
                end

                S_REL: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b0;
                        held  <= 1'b1;
                        cnt   <= prer;
                        state <= S_DOWN;
                    end
                end

                S_DOWN: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        state <= B_LOW;
                    end
                end

                B_LOW: begin
                    if (cnt == 16'd0) begin
                        cnt <= prer;
                        if (bitcnt < 4'd9) begin
                            state <= B_SET1;
                            if (cmd_wr)
                                sda_o <= (bitcnt == 4'd8) ? 1'b1 : tsh[7];
                            else
                                sda_o <= (bitcnt == 4'd8) ? cmd_ack : 1'b1;
                        end else if (cmd_sto) begin
                            state <= P_A;
                            sda_o <= 1'b0;
                        end else begin
                            state <= IDLE;
                            if_r  <= 1'b1;
                            tip   <= 1'b0;
                        end
                    end
                end

                B_SET1: begin
                    if (cnt == 16'd0) begin
                        cnt   <= prer;
                        state <= B_SET2;
                    end
                end

                B_SET2: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= B_HWAIT;
                    end
                end

                B_HWAIT: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= B_HIGH;
                    end
                end

                B_HIGH: begin
                    if (cnt == 16'd0) begin
                        if (cmd_rd && bitcnt < 4'd8) begin
                            rsh <= {rsh[6:0], sda_i};
                            if (bitcnt == 4'd7) rxr <= {rsh[6:0], sda_i};
                        end
                        if (cmd_wr) begin
                            if (bitcnt < 4'd8) tsh <= {tsh[6:0], 1'b0};
                            else if (bitcnt == 4'd8) rxack <= sda_i;
                        end
                        bitcnt <= bitcnt + 4'd1;
                        scl_o  <= 1'b0;
                        cnt    <= prer;
                        state  <= B_LOW;
                    end
                end

                P_A: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= P_B_W;
                    end
                end

                P_B_W: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= P_B;
                    end
                end

                P_B: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b1;
                        cnt   <= prer;
                        state <= P_C;
                    end
                end

                P_C: begin
                    if (cnt == 16'd0) begin
                        state <= IDLE;
                        held  <= 1'b0;
                        if_r  <= 1'b1;
                        tip   <= 1'b0;
                    end
                end

                default: state <= IDLE;
            endcase

            // arbitration lost overrides
            if (al_now) begin
                scl_o     <= 1'b1;
                sda_o     <= 1'b1;
                state     <= IDLE;
                held      <= 1'b0;
                tip       <= 1'b0;
                al        <= 1'b1;
                if_r      <= 1'b1;
                cmd_start <= 1'b0;
            end
        end
    end

endmodule
