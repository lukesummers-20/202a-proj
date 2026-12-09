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
        IDLE, R1, R2, R3, R4, BS, BA, BB, BL, T1, T2, T3, DONE
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sreg;
    logic        rxack, busy, al, tip, ifl;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        held;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        scl_prev, sda_prev;

    logic acc, cr_w, cmd_go, tick;
    logic start_det, stop_det;
    logic chk, stp_al, al_evt, in_cmd_nostop;
    logic [7:0] sr_val;
    logic [7:0] rdata;

    function automatic logic bit_sda(input logic wr, input logic [3:0] n,
                                     input logic b, input logic ack);
        if (wr) return (n < 4'd8) ? b : 1'b1;
        else    return (n < 4'd8) ? 1'b1 : ack;
    endfunction

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        cr_w      = acc & we_i & (adr_i == 3'd4);
        cmd_go    = cr_w & en & (dat_i[6] | dat_i[5] | dat_i[4]);
        tick      = (cnt == 16'd0);
        start_det = scl_i & scl_prev & sda_prev & ~sda_i;
        stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;
        in_cmd_nostop = (state == R1) || (state == R2) || (state == R3) ||
                        (state == R4) || (state == BS) || (state == BA) ||
                        (state == BB) || (state == BL);
        chk = ((state == BA) || (state == BB)) && scl_i && sda_o && ~sda_i &&
              ((c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8) && c_ack));
        stp_al = stop_det && in_cmd_nostop;
        al_evt = chk | stp_al;
        sr_val = {rxack, busy, al, 3'b000, tip, ifl};
        sr_val[4:2] = 3'b000;
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr_val;
            default: rdata = 8'h00;
        endcase
        inta_o = ifl & ien;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sreg     <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            ifl      <= 1'b0;
            c_sta    <= 1'b0;
            c_sto    <= 1'b0;
            c_rd     <= 1'b0;
            c_wr     <= 1'b0;
            c_ack    <= 1'b0;
            held     <= 1'b0;
            bitcnt   <= 4'd0;
            cnt      <= 16'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            ack_o    <= acc;
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            busy     <= (busy | start_det) & ~stop_det;

            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        default: ;
                    endcase
                end
            end

            if (cr_w && dat_i[0]) ifl <= 1'b0;

            if (!tick) cnt <= cnt - 16'd1;

            case (state)
                IDLE: begin
                    if (cmd_go) begin
                        c_sta  <= dat_i[7];
                        c_sto  <= dat_i[6];
                        c_rd   <= dat_i[5];
                        c_wr   <= dat_i[4];
                        c_ack  <= dat_i[3];
                        tip    <= dat_i[5] | dat_i[4];
                        sreg   <= txr;
                        bitcnt <= 4'd0;
                        cnt    <= prer;
                        if (dat_i[7]) al <= 1'b0;
                        if (dat_i[7]) begin
                            if (held) begin
                                state <= R1;
                                sda_o <= 1'b1;
                            end else begin
                                state <= R2;
                                scl_o <= 1'b1;
                                sda_o <= 1'b1;
                            end
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= BS;
                            scl_o <= 1'b0;
                            sda_o <= dat_i[4] ? txr[7] : 1'b1;
                        end else begin
                            state <= T1;
                            scl_o <= 1'b0;
                            sda_o <= 1'b0;
                        end
                    end
                end
                R1: begin
                    if (tick) begin
                        state <= R2;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                end
                R2: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= R3;
                        sda_o <= 1'b0;
                        cnt   <= prer;
                    end
                end
                R3: begin
                    if (tick) begin
                        state <= R4;
                        scl_o <= 1'b0;
                        cnt   <= prer;
                    end
                end
                R4: begin
                    if (tick) begin
                        state  <= BS;
                        sda_o  <= bit_sda(c_wr, 4'd0, sreg[7], c_ack);
                        bitcnt <= 4'd0;
                        cnt    <= prer;
                    end
                end
                BS: begin
                    if (tick) begin
                        state <= BA;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                end
                BA: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        if (c_wr && (bitcnt == 4'd8)) rxack <= sda_i;
                        if (c_rd && (bitcnt < 4'd8)) sreg <= {sreg[6:0], sda_i};
                        state <= BB;
                        cnt   <= prer;
                    end
                end
                BB: begin
                    if (tick) begin
                        state <= BL;
                        scl_o <= 1'b0;
                        cnt   <= prer;
                    end
                end
                BL: begin
                    if (tick) begin
                        cnt <= prer;
                        if (bitcnt < 4'd8) begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= BS;
                            if (c_wr) sreg <= {sreg[6:0], 1'b0};
                            sda_o  <= bit_sda(c_wr, bitcnt + 4'd1, sreg[6], c_ack);
                        end else if (c_sto) begin
                            state <= T1;
                            sda_o <= 1'b0;
                        end else begin
                            state <= DONE;
                        end
                    end
                end
                T1: begin
                    if (tick) begin
                        state <= T2;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                end
                T2: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= T3;
                        sda_o <= 1'b1;
                        cnt   <= prer;
                    end
                end
                T3: begin
                    if (tick) begin
                        state <= DONE;
                    end
                end
                DONE: begin
                    state <= IDLE;
                    tip   <= 1'b0;
                    held  <= ~c_sto;
                    ifl   <= 1'b1;
                    if (c_rd) rxr <= sreg;
                end
                default: state <= IDLE;
            endcase

            if (al_evt) begin
                state <= IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
