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

    typedef enum logic [1:0] {S_IDLE, S_START, S_DATA, S_STOP} state_t;

    // registers
    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        if_r, al_r, tip_r, rxack_r, busy_r;
    state_t      st, n_st;
    logic [1:0]  ph, n_ph;
    logic [3:0]  bitn, n_bit;
    logic [15:0] cnt, n_cnt;
    logic        n_scl, n_sda;
    logic        sda_p, scl_p;

    // bus access
    logic fire;
    assign fire = cyc_i & stb_i & ~ack_o;

    // bus condition detection
    logic start_det, stop_det;
    assign start_det = scl_i & scl_p & ~sda_i &  sda_p;
    assign stop_det  = scl_i & scl_p &  sda_i & ~sda_p;

    logic [7:0] sr_val;
    assign sr_val = {rxack_r, busy_r, al_r, 3'b000, tip_r, if_r};

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b000000};
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr_val;
            default: rdata = 8'h00;
        endcase
    end

    assign inta_o = if_r & ien;

    // core next-state logic
    logic can_count, tick, sample, complete, lost, lost1, lost2, start_cmd;
    logic [7:0] n_sh;

    always_comb begin
        n_st = st; n_ph = ph; n_bit = bitn; n_cnt = cnt;
        n_scl = scl_o; n_sda = sda_o; n_sh = sh;
        complete = 1'b0;
        can_count = ~(scl_o & ~scl_i);
        tick = can_count & (cnt == 16'd0);
        sample = tick & (st == S_DATA) & (ph == 2'd1);
        start_cmd = fire & we_i & (adr_i == 3'd4) & en & (|dat_i[6:4]) & (st == S_IDLE);

        lost1 = sample & ~sda_i &
                ((c_wr & (bitn < 4'd8) & sda_o) | (c_rd & (bitn == 4'd8) & c_ack));
        lost2 = stop_det & (st != S_IDLE) & (st != S_STOP);
        lost  = lost1 | lost2;

        if (st == S_IDLE) begin
            if (start_cmd) begin
                n_cnt = prer;
                n_ph  = 2'd0;
                n_bit = 4'd0;
                n_sh  = txr;
                if (dat_i[7]) begin
                    n_st = S_START;
                    n_sda = 1'b1;
                end else if (dat_i[5] | dat_i[4]) begin
                    n_st = S_DATA;
                    n_scl = 1'b0;
                    n_sda = dat_i[4] ? txr[7] : 1'b1;
                end else begin
                    n_st = S_STOP;
                    n_scl = 1'b0;
                    n_sda = 1'b0;
                end
            end
        end else begin
            if (can_count) n_cnt = cnt - 16'd1;
            if (tick) begin
                n_cnt = prer;
                case (st)
                    S_START: begin
                        case (ph)
                            2'd0: begin n_ph = 2'd1; n_scl = 1'b1; end
                            2'd1: begin n_ph = 2'd2; n_sda = 1'b0; end
                            2'd2: begin n_ph = 2'd3; n_scl = 1'b0; end
                            default: begin
                                n_ph = 2'd0; n_bit = 4'd0;
                                n_scl = 1'b0;
                                if (c_rd | c_wr) begin
                                    n_st = S_DATA;
                                    n_sda = c_wr ? sh[7] : 1'b1;
                                end else begin
                                    n_st = S_STOP;
                                    n_sda = 1'b0;
                                end
                            end
                        endcase
                    end
                    S_DATA: begin
                        case (ph)
                            2'd0: begin n_ph = 2'd1; n_scl = 1'b1; end
                            2'd1: begin
                                n_ph = 2'd2;
                                if (bitn < 4'd8) n_sh = {sh[6:0], sda_i};
                            end
                            2'd2: begin n_ph = 2'd3; n_scl = 1'b0; end
                            default: begin
                                if (bitn == 4'd8) begin
                                    if (c_sto) begin
                                        n_st = S_STOP; n_ph = 2'd0;
                                        n_scl = 1'b0; n_sda = 1'b0;
                                    end else begin
                                        n_st = S_IDLE;
                                        complete = 1'b1;
                                    end
                                end else begin
                                    n_bit = bitn + 4'd1;
                                    n_ph = 2'd0;
                                    if (c_wr) n_sda = (bitn == 4'd7) ? 1'b1 : sh[7];
                                    else      n_sda = (bitn == 4'd7) ? c_ack : 1'b1;
                                end
                            end
                        endcase
                    end
                    S_STOP: begin
                        case (ph)
                            2'd0: begin n_ph = 2'd1; n_scl = 1'b1; end
                            2'd1: begin n_ph = 2'd2; n_sda = 1'b1; end
                            default: begin n_st = S_IDLE; complete = 1'b1; end
                        endcase
                    end
                    default: begin
                        n_st = S_IDLE;
                    end
                endcase
            end
        end

        if (lost) begin
            n_st = S_IDLE;
            n_scl = 1'b1;
            n_sda = 1'b1;
            complete = 1'b0;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            en      <= 1'b0;
            ien     <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sh      <= 8'h00;
            c_sta   <= 1'b0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            if_r    <= 1'b0;
            al_r    <= 1'b0;
            tip_r   <= 1'b0;
            rxack_r <= 1'b0;
            busy_r  <= 1'b0;
            st      <= S_IDLE;
            ph      <= 2'd0;
            bitn    <= 4'd0;
            cnt     <= 16'd0;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            sda_p   <= 1'b1;
            scl_p   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            ack_o <= fire;
            if (fire) dat_o <= rdata;

            sda_p <= sda_i;
            scl_p <= scl_i;

            if (start_det)     busy_r <= 1'b1;
            else if (stop_det) busy_r <= 1'b0;

            // register writes
            if (fire & we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0] & ~(~en & (|dat_i[6:4]))) if_r <= 1'b0;
                    end
                    default: ;
                endcase
            end

            if (start_cmd) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip_r <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al_r <= 1'b0;
            end

            // core state
            st    <= n_st;
            ph    <= n_ph;
            bitn  <= n_bit;
            cnt   <= n_cnt;
            scl_o <= n_scl;
            sda_o <= n_sda;
            if (!lost) sh <= n_sh;
            else       sh <= sh;

            if (sample & ~lost) begin
                if (c_rd & (bitn == 4'd7)) rxr <= {sh[6:0], sda_i};
                if (c_wr & (bitn == 4'd8)) rxack_r <= sda_i;
            end

            // status set (overrides clears)
            if (lost) begin
                al_r  <= 1'b1;
                if_r  <= 1'b1;
                tip_r <= 1'b0;
            end else if (complete) begin
                if_r  <= 1'b1;
                tip_r <= 1'b0;
            end
        end
    end

endmodule
