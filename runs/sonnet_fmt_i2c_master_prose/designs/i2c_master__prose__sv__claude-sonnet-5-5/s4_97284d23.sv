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
        S_IDLE, S_ST0, S_ST1, S_ST2, S_ST3,
        S_B1, S_B2, S_B3, S_B4,
        S_SP1, S_SP2, S_SP3, S_DONE
    } state_t;

    state_t state;

    logic [15:0] prer, cnt;
    logic        en, ien, if_r, al, tip, rxack, busy;
    logic [7:0]  txr, rxr, sr;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic [3:0]  bitcnt;
    logic        prev_scl, prev_sda;

    logic        acc, cmd_start, cmd_acc, do_iack;
    logic        scl_hi_state, cen, pdone;
    logic        stop_det, start_det;
    logic        in_cmd, in_bit_hi, arb_bit, al_ev;
    logic [7:0]  rdata;

    function automatic logic bit_val(input logic [3:0] idx, input logic wr,
                                     input logic ack, input logic [7:0] t);
        if (wr) begin
            if (idx < 4'd8) return t[~idx[2:0]];
            else            return 1'b1;
        end else begin
            if (idx == 4'd8) return ack;
            else             return 1'b1;
        end
    endfunction

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        cmd_start = dat_i[6] | dat_i[5] | dat_i[4];
        cmd_acc   = acc & we_i & (adr_i == 3'd4) & cmd_start & en & (state == S_IDLE);
        do_iack   = acc & we_i & (adr_i == 3'd4) & dat_i[0] & (~cmd_start | en);

        scl_hi_state = (state == S_ST1) | (state == S_B3) | (state == S_B4) | (state == S_SP2);
        cen   = scl_hi_state ? scl_i : 1'b1;
        pdone = cen & (cnt == 16'd0);

        stop_det  = scl_i & prev_scl &  sda_i & ~prev_sda;
        start_det = scl_i & prev_scl & ~sda_i &  prev_sda;

        in_cmd = (state == S_ST0) | (state == S_ST1) | (state == S_ST2) | (state == S_ST3) |
                 (state == S_B1)  | (state == S_B2)  | (state == S_B3)  | (state == S_B4);
        in_bit_hi = (state == S_B3) | (state == S_B4);
        arb_bit = c_wr ? (bitcnt < 4'd8) : (bitcnt == 4'd8);

        al_ev = (in_cmd & stop_det) |
                (in_bit_hi & scl_i & sda_o & ~sda_i & arb_bit);

        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b0, tip, if_r};
            default: rdata = 8'h00;
        endcase

        inta_o = if_r & ien;
    end

    always_ff @(posedge clk) begin
        prev_scl <= scl_i;
        prev_sda <= sda_i;
        ack_o    <= acc;
        if (acc) dat_o <= rdata;

        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            prer   <= 16'hFFFF;
            cnt    <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            if_r   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sr     <= 8'h00;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            bitcnt <= 4'd0;
            state  <= S_IDLE;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            // bus busy tracking
            if (start_det)      busy <= 1'b1;
            else if (stop_det)  busy <= 1'b0;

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
            if (do_iack) if_r <= 1'b0;

            // phase counter
            if (!cen)              cnt <= prer;
            else if (cnt == 16'd0) cnt <= prer;
            else                   cnt <= cnt - 16'd1;

            case (state)
                S_IDLE: begin
                    if (cmd_acc) begin
                        c_sto  <= dat_i[6];
                        c_rd   <= dat_i[5];
                        c_wr   <= dat_i[4];
                        c_ack  <= dat_i[3];
                        tip    <= dat_i[5] | dat_i[4];
                        cnt    <= prer;
                        bitcnt <= 4'd0;
                        if (dat_i[7]) begin
                            al    <= 1'b0;
                            sda_o <= 1'b1;
                            state <= S_ST0;
                        end else if (dat_i[5] | dat_i[4]) begin
                            sda_o <= bit_val(4'd0, dat_i[4], dat_i[3], txr);
                            state <= S_B2;
                        end else begin
                            sda_o <= 1'b0;
                            state <= S_SP1;
                        end
                    end
                end
                S_ST0: if (pdone) begin scl_o <= 1'b1; state <= S_ST1; end
                S_ST1: if (pdone) begin sda_o <= 1'b0; state <= S_ST2; end
                S_ST2: if (pdone) begin scl_o <= 1'b0; state <= S_ST3; end
                S_ST3: if (pdone) begin
                    sda_o  <= bit_val(4'd0, c_wr, c_ack, txr);
                    bitcnt <= 4'd0;
                    state  <= S_B2;
                end
                S_B1: if (pdone) begin
                    if (bitcnt == 4'd9) begin
                        if (c_sto) begin
                            sda_o <= 1'b0;
                            state <= S_SP1;
                        end else begin
                            state <= S_DONE;
                        end
                    end else begin
                        sda_o <= bit_val(bitcnt, c_wr, c_ack, txr);
                        state <= S_B2;
                    end
                end
                S_B2: if (pdone) begin scl_o <= 1'b1; state <= S_B3; end
                S_B3: if (pdone) begin
                    if (c_rd && bitcnt < 4'd8) sr <= {sr[6:0], sda_i};
                    if (c_wr && bitcnt == 4'd8) rxack <= sda_i;
                    state <= S_B4;
                end
                S_B4: if (pdone) begin
                    scl_o  <= 1'b0;
                    bitcnt <= bitcnt + 4'd1;
                    state  <= S_B1;
                end
                S_SP1: if (pdone) begin scl_o <= 1'b1; state <= S_SP2; end
                S_SP2: if (pdone) begin sda_o <= 1'b1; state <= S_SP3; end
                S_SP3: if (pdone) state <= S_DONE;
                S_DONE: begin
                    tip   <= 1'b0;
                    if_r  <= 1'b1;
                    if (c_rd) rxr <= sr;
                    state <= S_IDLE;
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
            end
        end
    end

endmodule
