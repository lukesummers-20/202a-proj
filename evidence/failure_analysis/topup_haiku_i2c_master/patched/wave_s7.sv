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
        S_IDLE, S_HOLD, S_RS0, S_RS1, S_SDAL, S_SCLL,
        S_BLO, S_BSET, S_BHI1, S_BHI2, S_EOB,
        S_STO0, S_STO1, S_STO2
    } state_t;

    state_t      st;
    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr, rxsh, rxr;
    logic        if_r, tip_r, al_r, busy_r, rxack_r;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic [3:0]  bcnt;
    logic [15:0] tcnt;
    logic        sda_prev;
    logic        acc, cmd_acc;
    logic        scl_c, sda_c, bitval;
    logic        stall, adv, in_cmd, stop_seen, al_cond;

    assign acc     = cyc_i && stb_i && !ack_o;
    assign cmd_acc = acc && we_i && (adr_i == 3'd4) && ctr[7] &&
                     (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]);

    // bit value driven during the current byte bit (or ninth bit)
    always_comb begin
        if (bcnt == 4'd8) bitval = c_rd ? c_ack : 1'b1;
        else              bitval = c_wr ? txr[~bcnt[2:0]] : 1'b1;
    end

    // state-dependent clock and data outputs
    always_comb begin
        case (st)
            S_IDLE:           begin scl_c = 1'b1; sda_c = 1'b1;   end
            S_HOLD, S_RS0:    begin scl_c = 1'b0; sda_c = 1'b1;   end
            S_RS1:            begin scl_c = 1'b1; sda_c = 1'b1;   end
            S_SDAL:           begin scl_c = 1'b1; sda_c = 1'b0;   end
            S_SCLL:           begin scl_c = 1'b0; sda_c = 1'b0;   end
            S_BLO:            begin scl_c = 1'b0; sda_c = sda_o;  end
            S_BSET, S_EOB:    begin scl_c = 1'b0; sda_c = bitval; end
            S_BHI1, S_BHI2:   begin scl_c = 1'b1; sda_c = bitval; end
            S_STO0:           begin scl_c = 1'b0; sda_c = 1'b0;   end
            S_STO1:           begin scl_c = 1'b1; sda_c = 1'b0;   end
            S_STO2:           begin scl_c = 1'b1; sda_c = 1'b1;   end
            default:          begin scl_c = 1'b1; sda_c = 1'b1;   end
        endcase
    end

    // clock stretching: count a phase only while the released clock is high
    assign stall    = scl_c && !scl_i;
    assign adv      = !stall && (tcnt == prer);
    assign in_cmd   = (st != S_IDLE) && (st != S_HOLD) &&
                      (st != S_STO0) && (st != S_STO1) && (st != S_STO2);
    assign stop_seen = in_cmd && scl_i && sda_i && !sda_prev;
    assign al_cond  = (st == S_BHI1 || st == S_BHI2) && scl_i && !sda_i && sda_o &&
                      ((c_wr && bcnt != 4'd8) || (c_rd && bcnt == 4'd8 && c_ack));

    always_comb begin
        inta_o = if_r & ctr[6];
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st       <= S_IDLE;
            prer     <= 16'hFFFF;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxsh     <= 8'h00;
            rxr      <= 8'h00;
            if_r     <= 1'b0;
            tip_r    <= 1'b0;
            al_r     <= 1'b0;
            busy_r   <= 1'b0;
            rxack_r  <= 1'b0;
            c_sta    <= 1'b0;
            c_sto    <= 1'b0;
            c_rd     <= 1'b0;
            c_wr     <= 1'b0;
            c_ack    <= 1'b0;
            bcnt     <= 4'd0;
            tcnt     <= 16'd0;
            sda_prev <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
        end else begin
            sda_prev <= sda_i;
            ack_o    <= acc;
            scl_o    <= scl_c;
            sda_o    <= sda_c;

            // bus start/stop tracking
            if (sda_prev && !sda_i && scl_i)
                busy_r <= 1'b1;
            else if (!sda_prev && sda_i && scl_i)
                busy_r <= 1'b0;

            // register reads
            if (acc) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= ctr;
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= {rxack_r, busy_r, al_r, 3'b000, tip_r, if_r};
                    default: dat_o <= 8'h00;
                endcase
            end

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0:    prer[7:0]  <= dat_i;
                    3'd1:    prer[15:8] <= dat_i;
                    3'd2:    ctr        <= {dat_i[7:6], 6'b000000};
                    3'd3:    txr        <= dat_i;
                    3'd4:    if (dat_i[0]) if_r <= 1'b0;
                    default: ;
                endcase
            end

            if (cmd_acc) begin
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                tip_r <= 1'b1;
                bcnt  <= 4'd0;
                tcnt  <= 16'd0;
                if (dat_i[7]) al_r <= 1'b0;
                if (dat_i[7])
                    st <= (st == S_IDLE) ? S_RS1 : S_RS0;
                else if (dat_i[6] && !dat_i[5] && !dat_i[4])
                    st <= S_STO0;
                else
                    st <= S_BLO;
            end else if (stop_seen || al_cond) begin
                // arbitration lost: release lines, abandon command
                st    <= S_IDLE;
                tip_r <= 1'b0;
                al_r  <= 1'b1;
                if_r  <= 1'b1;
                tcnt  <= 16'd0;
            end else begin
                case (st)
                    S_IDLE, S_HOLD: tcnt <= 16'd0;
                    default: begin
                        if (adv)        tcnt <= 16'd0;
                        else if (!stall) tcnt <= tcnt + 16'd1;
                    end
                endcase

                case (st)
                    S_RS0:  if (adv) st <= S_RS1;
                    S_RS1:  if (adv) st <= S_SDAL;
                    S_SDAL: if (adv) st <= S_SCLL;
                    S_SCLL: if (adv) st <= (c_wr || c_rd) ? S_BLO : S_STO0;
                    S_BLO:  if (adv) st <= S_BSET;
                    S_BSET: if (adv) st <= S_BHI1;
                    S_BHI1: if (adv) st <= S_BHI2;
                    S_BHI2: if (adv) begin
                        if (c_rd && bcnt != 4'd8)
                            rxsh <= {rxsh[6:0], sda_i};
                        if (c_wr && bcnt == 4'd8)
                            rxack_r <= sda_i;
                        if (bcnt == 4'd8) begin
                            st <= S_EOB;
                        end else begin
                            st   <= S_BLO;
                            bcnt <= bcnt + 4'd1;
                        end
                    end
                    S_EOB: if (adv) begin
                        if (c_rd) rxr <= rxsh;
                        if (c_sto) begin
                            st <= S_STO0;
                        end else begin
                            st    <= S_HOLD;
                            tip_r <= 1'b0;
                            if_r  <= 1'b1;
                            if (c_rd) rxr <= rxsh;
                        end
                    end
                    S_STO0: if (adv) st <= S_STO1;
                    S_STO1: if (adv) st <= S_STO2;
                    S_STO2: if (adv) begin
                        st    <= S_IDLE;
                        tip_r <= 1'b0;
                        if_r  <= 1'b1;
                    end
                    default: ;
                endcase
            end
        end
    end

    // status register view (kept for clarity; SR is assembled above)
    logic unused_ok;
    assign unused_ok = c_sta;

endmodule
