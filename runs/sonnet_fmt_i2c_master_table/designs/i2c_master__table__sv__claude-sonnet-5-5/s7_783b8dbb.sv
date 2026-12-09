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
        S_RS1,
        S_SETUP,
        S_START,
        S_L1,
        S_L2,
        S_H1,
        S_H2,
        S_STP1,
        S_STP1B,
        S_STP2,
        S_STP3
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic [7:0]  tx_shift, rx_shift;
    logic        rxack, busy, al, tip, if_r;
    logic        held;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        sda_q, scl_q;

    logic        acc;
    logic        start_det, stop_det;
    logic        in_h, in_stp, arb_en, al_now;
    logic        sda_bit;
    logic [7:0]  sr;
    logic [7:0]  rd_mux;

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        start_det = scl_i & scl_q & sda_q & ~sda_i;
        stop_det  = scl_i & scl_q & ~sda_q & sda_i;
        in_h      = (state == S_H1) | (state == S_H2);
        in_stp    = (state == S_STP1) | (state == S_STP1B) |
                    (state == S_STP2) | (state == S_STP3);
        arb_en    = (c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8));
        al_now    = (in_h & arb_en & sda_o & ~sda_i & scl_i) |
                    (stop_det & (state != S_IDLE) & ~in_stp);
        sr        = {rxack, busy, al, 3'b000, tip, if_r};
        inta_o    = if_r & ien;

        if (bitcnt < 4'd8)
            sda_bit = c_wr ? tx_shift[7] : 1'b1;
        else
            sda_bit = c_wr ? 1'b1 : c_ack;

        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = {en, ien, 6'b000000};
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = sr;
            default: rd_mux = 8'h00;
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
            tx_shift <= 8'h00;
            rx_shift <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            if_r     <= 1'b0;
            held     <= 1'b0;
            c_sto    <= 1'b0;
            c_rd     <= 1'b0;
            c_wr     <= 1'b0;
            c_ack    <= 1'b0;
            bitcnt   <= 4'd0;
            cnt      <= 16'd0;
            sda_q    <= 1'b1;
            scl_q    <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            sda_q <= sda_i;
            scl_q <= scl_i;
            ack_o <= acc;

            // bus monitor
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (acc) begin
                dat_o <= rd_mux;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        3'd4: if (dat_i[0]) if_r <= 1'b0;
                        default: ;
                    endcase
                end
            end

            // core FSM
            if (al_now) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
                tip   <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (acc && we_i && (adr_i == 3'd4) && en &&
                            (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            c_sto    <= dat_i[6];
                            c_rd     <= dat_i[5];
                            c_wr     <= dat_i[4];
                            c_ack    <= dat_i[3];
                            tx_shift <= txr;
                            bitcnt   <= 4'd0;
                            cnt      <= prer;
                            if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                            if (dat_i[7]) begin
                                al <= 1'b0;
                                if (held) begin
                                    state <= S_RS1;
                                    sda_o <= 1'b1;
                                end else begin
                                    state <= S_SETUP;
                                    scl_o <= 1'b1;
                                    sda_o <= 1'b1;
                                end
                            end else if (dat_i[5] | dat_i[4]) begin
                                state <= S_L1;
                                scl_o <= 1'b0;
                            end else if (held) begin
                                state <= S_STP1;
                                scl_o <= 1'b0;
                            end else begin
                                if_r <= 1'b1;
                            end
                        end
                    end

                    S_RS1: begin
                        if (cnt == 16'd0) begin
                            state <= S_SETUP;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SETUP: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            state <= S_START;
                            sda_o <= 1'b0;
                            held  <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_START: begin
                        if (cnt == 16'd0) begin
                            state <= S_L1;
                            scl_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L1: begin
                        if (cnt == 16'd0) begin
                            state <= S_L2;
                            sda_o <= sda_bit;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L2: begin
                        if (cnt == 16'd0) begin
                            state <= S_H1;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_H1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            state <= S_H2;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_H2: begin
                        if (cnt == 16'd0) begin
                            cnt   <= prer;
                            scl_o <= 1'b0;
                            if (bitcnt < 4'd8) begin
                                if (c_rd) begin
                                    rx_shift <= {rx_shift[6:0], sda_i};
                                    if (bitcnt == 4'd7)
                                        rxr <= {rx_shift[6:0], sda_i};
                                end
                                if (c_wr) tx_shift <= {tx_shift[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                                state  <= S_L1;
                            end else begin
                                if (c_wr) rxack <= sda_i;
                                if (c_sto) begin
                                    state <= S_STP1;
                                end else begin
                                    state <= S_IDLE;
                                    held  <= 1'b1;
                                    if_r  <= 1'b1;
                                    tip   <= 1'b0;
                                end
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STP1: begin
                        if (cnt == 16'd0) begin
                            state <= S_STP1B;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STP1B: begin
                        if (cnt == 16'd0) begin
                            state <= S_STP2;
                            scl_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STP2: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            state <= S_STP3;
                            sda_o <= 1'b1;
                            cnt   <= prer;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_STP3: begin
                        if (cnt == 16'd0) begin
                            state <= S_IDLE;
                            held  <= 1'b0;
                            if_r  <= 1'b1;
                            tip   <= 1'b0;
                        end else cnt <= cnt - 16'd1;
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
