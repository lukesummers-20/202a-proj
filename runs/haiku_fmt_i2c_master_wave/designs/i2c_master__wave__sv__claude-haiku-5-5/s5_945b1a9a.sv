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

    typedef enum logic [1:0] {S_IDLE, S_START, S_BYTE, S_STOP} state_t;

    state_t      st;
    logic [15:0] prer;
    logic [15:0] cnt;
    logic [7:0]  txr, rxr, shreg;
    logic        en, ien, iflag, tip, al, busy, rxack, hold, sda_r;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic [1:0]  ph;
    logic [3:0]  bitc;
    logic        pend, prev_scl, prev_sda;

    logic        acc, tmo, adv, dat_bit, start_det, stop_det;
    logic        sample_ok, bit_lost, al_ev;
    logic [7:0]  rd_val;

    // ---------------- combinational helpers ----------------
    always_comb begin
        acc       = cyc_i && stb_i && !pend;
        tmo       = (cnt >= prer);
        adv       = tmo && (ph != 2'd1 || scl_i);
        dat_bit   = (bitc < 4'd8) ? (c_wr ? shreg[7] : 1'b1) : (c_wr ? 1'b1 : c_ack);
        start_det = scl_i && prev_scl && !sda_i && prev_sda;
        stop_det  = scl_i && prev_scl && sda_i && !prev_sda;
        sample_ok = adv && (ph == 2'd2);
        bit_lost  = (bitc < 4'd8) ? (c_wr && shreg[7] && !sda_i)
                                  : (c_rd && c_ack && !sda_i);
        al_ev     = (st == S_BYTE) && (stop_det || (sample_ok && bit_lost));
    end

    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en, ien, 6'b0};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_val = 8'h00;
        endcase
    end

    always_comb begin
        inta_o = iflag && ien;
    end

    // ---------------- line drivers ----------------
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;
        case (st)
            S_IDLE: begin
                scl_o = ~hold;
                sda_o = hold ? sda_r : 1'b1;
            end
            S_START: begin
                case (ph)
                    2'd0:    begin scl_o = ~hold; sda_o = 1'b1; end
                    2'd1:    begin scl_o = 1'b1;  sda_o = 1'b1; end
                    2'd2:    begin scl_o = 1'b1;  sda_o = 1'b0; end
                    default: begin scl_o = 1'b0;  sda_o = 1'b0; end
                endcase
            end
            S_BYTE: begin
                scl_o = (ph == 2'd1 || ph == 2'd2) ? 1'b1 : 1'b0;
                sda_o = dat_bit;
            end
            S_STOP: begin
                case (ph)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b1; sda_o = 1'b1; end
                endcase
            end
            default: begin scl_o = 1'b1; sda_o = 1'b1; end
        endcase
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            shreg  <= 8'h00;
            iflag  <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            hold   <= 1'b0;
            sda_r  <= 1'b1;
            st     <= S_IDLE;
            ph     <= 2'd0;
            cnt    <= 16'd0;
            bitc   <= 4'd0;
            c_sta  <= 1'b0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            pend   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            sda_r    <= sda_o;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // ---------- bus interface (first, so core completion wins) ----------
            ack_o <= acc;
            if (!(cyc_i && stb_i)) pend <= 1'b0;
            else if (acc)          pend <= 1'b1;

            if (acc) begin
                dat_o <= rd_val;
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
                            if (dat_i[0]) iflag <= 1'b0;
                            if (en && !tip && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                                c_sta <= dat_i[7];
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                tip   <= 1'b1;
                                if (dat_i[7]) al <= 1'b0;
                                st    <= dat_i[7] ? S_START :
                                         ((dat_i[5] | dat_i[4]) ? S_BYTE : S_STOP);
                                ph    <= 2'd0;
                                cnt   <= 16'd0;
                                bitc  <= 4'd0;
                                shreg <= txr;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // ---------- command engine ----------
            if (st != S_IDLE) begin
                if (al_ev) begin
                    st    <= S_IDLE;
                    tip   <= 1'b0;
                    al    <= 1'b1;
                    iflag <= 1'b1;
                    hold  <= 1'b0;
                    ph    <= 2'd0;
                    cnt   <= 16'd0;
                    bitc  <= 4'd0;
                end else if (adv) begin
                    cnt <= 16'd0;
                    ph  <= ph + 2'd1;
                    case (st)
                        S_START: begin
                            if (ph == 2'd3) begin
                                st  <= S_BYTE;
                                hold <= 1'b1;
                                ph  <= 2'd0;
                            end
                        end
                        S_BYTE: begin
                            if (ph == 2'd2) begin
                                if (bitc < 4'd8) begin
                                    if (c_rd) shreg <= {shreg[6:0], sda_i};
                                end else begin
                                    if (c_wr) rxack <= sda_i;
                                end
                            end
                            if (ph == 2'd3) begin
                                if (bitc < 4'd8) begin
                                    if (c_wr) shreg <= {shreg[6:0], 1'b0};
                                    bitc <= bitc + 4'd1;
                                    ph   <= 2'd0;
                                end else begin
                                    if (c_rd) rxr <= shreg;
                                    bitc <= 4'd0;
                                    ph   <= 2'd0;
                                    if (c_sto) begin
                                        st <= S_STOP;
                                    end else begin
                                        st    <= S_IDLE;
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                    end
                                end
                            end
                        end
                        S_STOP: begin
                            if (ph == 2'd2) begin
                                st    <= S_IDLE;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                                hold  <= 1'b0;
                                ph    <= 2'd0;
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    if (ph == 2'd1 && !scl_i) cnt <= 16'd0;
                    else if (!tmo)            cnt <= cnt + 16'd1;
                end
            end
        end
    end

endmodule
