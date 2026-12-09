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
        S_IDLE, S_RS0, S_RS1, S_ST, S_L1, S_L2, S_H1, S_H2, S_SP0, S_SP1, S_SP2
    } state_t;

    state_t st;

    logic [15:0] prer, cnt;
    logic [7:0]  ctr, txr, rxr, txsh, rxsh;
    logic [3:0]  bitn;
    logic        scl_q, sda_q, held;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        rxack, busy, al, tip, if_r;
    logic        sda_d, scl_d;

    logic acc, cr_wr, cmd_go, tick;
    logic start_det, stop_det, chk, arb_bit, arb_stop, lost, nxt;
    logic [7:0] rdmux;

    assign scl_o = scl_q;
    assign sda_o = sda_q;

    always_comb begin
        acc    = cyc_i & stb_i & ~ack_o;
        cr_wr  = acc & we_i & (adr_i == 3'd4);
        cmd_go = cr_wr & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]) & (st == S_IDLE);
        tick   = (cnt == 16'd0);
        start_det = scl_i & scl_d & sda_d & ~sda_i;
        stop_det  = scl_i & scl_d & ~sda_d & sda_i;
        chk = (c_wr & (bitn < 4'd8)) | (c_rd & (bitn == 4'd8));
        arb_bit  = ((st == S_H1) | (st == S_H2)) & scl_i & sda_q & ~sda_i & chk;
        arb_stop = stop_det & (st != S_IDLE) & (st != S_SP0) & (st != S_SP1) & (st != S_SP2);
        lost = arb_bit | arb_stop;
        if (bitn < 4'd8) nxt = c_wr ? txsh[7] : 1'b1;
        else             nxt = c_wr ? 1'b1 : c_ack;
        inta_o = if_r & ctr[6];
        case (adr_i)
            3'd0: rdmux = prer[7:0];
            3'd1: rdmux = prer[15:8];
            3'd2: rdmux = ctr;
            3'd3: rdmux = rxr;
            3'd4: rdmux = {rxack, busy, al, 3'b000, tip, if_r};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st    <= S_IDLE;
            prer  <= 16'hFFFF;
            cnt   <= 16'd0;
            ctr   <= 8'h00;
            txr   <= 8'h00;
            rxr   <= 8'h00;
            txsh  <= 8'h00;
            rxsh  <= 8'h00;
            bitn  <= 4'd0;
            scl_q <= 1'b1;
            sda_q <= 1'b1;
            held  <= 1'b0;
            c_sta <= 1'b0;
            c_sto <= 1'b0;
            c_rd  <= 1'b0;
            c_wr  <= 1'b0;
            c_ack <= 1'b0;
            rxack <= 1'b0;
            busy  <= 1'b0;
            al    <= 1'b0;
            tip   <= 1'b0;
            if_r  <= 1'b0;
            sda_d <= 1'b1;
            scl_d <= 1'b1;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= acc;
            sda_d <= sda_i;
            scl_d <= scl_i;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            if (acc) begin
                dat_o <= rdmux;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr <= {dat_i[7:6], 6'b000000};
                        3'd3: txr <= dat_i;
                        default: ;
                    endcase
                end
            end

            if (cr_wr && dat_i[0]) if_r <= 1'b0;

            case (st)
                S_IDLE: begin
                    if (cmd_go) begin
                        c_sta <= dat_i[7];
                        c_sto <= dat_i[6];
                        c_rd  <= dat_i[5];
                        c_wr  <= dat_i[4];
                        c_ack <= dat_i[3];
                        txsh  <= txr;
                        bitn  <= 4'd0;
                        cnt   <= prer;
                        if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                        if (dat_i[7]) al <= 1'b0;
                        if (dat_i[7]) begin
                            if (held) begin
                                scl_q <= 1'b0; sda_q <= 1'b1; st <= S_RS0;
                            end else begin
                                scl_q <= 1'b1; sda_q <= 1'b1; st <= S_RS1;
                            end
                        end else if (dat_i[5] | dat_i[4]) begin
                            if (held) st <= S_L1;
                            else begin
                                scl_q <= 1'b0; sda_q <= 1'b1; st <= S_RS0;
                            end
                        end else begin
                            if (held) begin
                                sda_q <= 1'b0; scl_q <= 1'b0; st <= S_SP0;
                            end else begin
                                scl_q <= 1'b0; sda_q <= 1'b1; st <= S_RS0;
                            end
                        end
                    end
                end

                S_RS0: begin
                    if (tick) begin
                        cnt <= prer;
                        if (c_sta) begin
                            scl_q <= 1'b1; sda_q <= 1'b1; st <= S_RS1;
                        end else if (c_rd | c_wr) begin
                            st <= S_L1;
                        end else begin
                            sda_q <= 1'b0; st <= S_SP0;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_RS1: begin
                    if (!(scl_i & sda_i)) cnt <= prer;
                    else if (!tick) cnt <= cnt - 16'd1;
                    else begin
                        sda_q <= 1'b0; cnt <= prer; st <= S_ST;
                    end
                end

                S_ST: begin
                    if (tick) begin
                        scl_q <= 1'b0; cnt <= prer;
                        st <= (c_rd | c_wr) ? S_L1 : S_SP0;
                    end else cnt <= cnt - 16'd1;
                end

                S_L1: begin
                    if (tick) begin
                        cnt <= prer;
                        if (bitn == 4'd9) begin
                            sda_q <= 1'b0; st <= S_SP0;
                        end else begin
                            sda_q <= nxt;
                            if (c_wr && (bitn < 4'd8)) txsh <= {txsh[6:0], 1'b0};
                            st <= S_L2;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_L2: begin
                    if (tick) begin
                        scl_q <= 1'b1; cnt <= prer; st <= S_H1;
                    end else cnt <= cnt - 16'd1;
                end

                S_H1: begin
                    if (!scl_i) cnt <= prer;
                    else if (!tick) cnt <= cnt - 16'd1;
                    else begin
                        if (c_wr && bitn == 4'd8) rxack <= sda_i;
                        if (c_rd && bitn < 4'd8) begin
                            rxsh <= {rxsh[6:0], sda_i};
                            if (bitn == 4'd7) rxr <= {rxsh[6:0], sda_i};
                        end
                        cnt <= prer; st <= S_H2;
                    end
                end

                S_H2: begin
                    if (tick) begin
                        scl_q <= 1'b0; cnt <= prer;
                        if (bitn < 4'd8) begin
                            bitn <= bitn + 4'd1; st <= S_L1;
                        end else if (c_sto) begin
                            bitn <= 4'd9; st <= S_L1;
                        end else begin
                            st <= S_IDLE; held <= 1'b1; tip <= 1'b0; if_r <= 1'b1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_SP0: begin
                    if (tick) begin
                        scl_q <= 1'b1; cnt <= prer; st <= S_SP1;
                    end else cnt <= cnt - 16'd1;
                end

                S_SP1: begin
                    if (!scl_i) cnt <= prer;
                    else if (!tick) cnt <= cnt - 16'd1;
                    else begin
                        sda_q <= 1'b1; cnt <= prer; st <= S_SP2;
                    end
                end

                S_SP2: begin
                    if (tick) begin
                        st <= S_IDLE; held <= 1'b0; tip <= 1'b0; if_r <= 1'b1;
                    end else cnt <= cnt - 16'd1;
                end

                default: st <= S_IDLE;
            endcase

            // core disabled: keep lines released
            if (!ctr[7]) begin
                st    <= S_IDLE;
                scl_q <= 1'b1;
                sda_q <= 1'b1;
                held  <= 1'b0;
            end

            // arbitration lost overrides everything
            if (lost) begin
                st    <= S_IDLE;
                scl_q <= 1'b1;
                sda_q <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
            end
        end
    end

endmodule
