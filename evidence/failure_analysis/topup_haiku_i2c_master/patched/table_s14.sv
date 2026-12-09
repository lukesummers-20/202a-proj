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
        S_IDLE,   // lines released, bus not held
        S_HOLD,   // bus held, clock low, waiting for next command
        S_RS_A,   // repeated start: data released, clock low
        S_RS_B,   // clock released, data high
        S_RS_C,   // data falls while clock high
        S_RS_D,   // clock low, data low
        S_STO_A,  // stop: clock low, data low
        S_STO_B,  // stop: clock released, data low
        S_STO_C,  // stop: data released while clock high
        S_B_LO,   // byte bit: clock low, set data
        S_B_HI,   // byte bit: clock released, wait for clock high
        S_B_SMP,  // byte bit: clock high, sample data
        S_B_END   // byte bit: clock low, advance
    } state_t;

    state_t      state;
    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sh;
    logic [15:0] cnt;
    logic [3:0]  bitn;
    logic        sbit;
    logic        cr_sto, cr_rd, cr_wr, cr_ackb;
    logic        rxack, busy, al, tip, iflag;
    logic        sda_prev, scl_prev;

    logic        active, tick, start_seen, stop_seen, stop_gen;
    logic        data_bit, arb_chk;
    logic        scl_c, sda_c;

    assign active     = !(state == S_IDLE || state == S_HOLD);
    assign tick       = active && (cnt == 16'd0);
    assign start_seen = scl_prev && scl_i && sda_prev && !sda_i;
    assign stop_seen  = scl_prev && scl_i && !sda_prev && sda_i;
    assign stop_gen   = (state == S_STO_B) || (state == S_STO_C);
    assign inta_o     = iflag && ctr[6];

    // data driven on the data line during byte transfer
    always_comb begin
        if (bitn == 4'd8)
            data_bit = cr_rd ? cr_ackb : 1'b1;
        else
            data_bit = cr_wr ? sh[7] : 1'b1;
    end

    // arbitration is checked only when the core releases the line to send a 1
    always_comb begin
        arb_chk = ((bitn != 4'd8) && cr_wr) || ((bitn == 4'd8) && cr_rd);
    end

    // line drive outputs, decoded from the state
    always_comb begin
        scl_c = 1'b1;
        sda_c = 1'b1;
        case (state)
            S_IDLE:  begin scl_c = 1'b1; sda_c = 1'b1; end
            S_HOLD:  begin scl_c = 1'b0; sda_c = 1'b1; end
            S_RS_A:  begin scl_c = 1'b0; sda_c = 1'b1; end
            S_RS_B:  begin scl_c = 1'b1; sda_c = 1'b1; end
            S_RS_C:  begin scl_c = 1'b1; sda_c = 1'b0; end
            S_RS_D:  begin scl_c = 1'b0; sda_c = 1'b0; end
            S_STO_A: begin scl_c = 1'b0; sda_c = 1'b0; end
            S_STO_B: begin scl_c = 1'b1; sda_c = 1'b0; end
            S_STO_C: begin scl_c = 1'b1; sda_c = 1'b1; end
            S_B_LO:  begin scl_c = 1'b0; sda_c = data_bit; end
            S_B_HI:  begin scl_c = 1'b1; sda_c = data_bit; end
            S_B_SMP: begin scl_c = 1'b1; sda_c = data_bit; end
            S_B_END: begin scl_c = 1'b0; sda_c = data_bit; end
            default: begin scl_c = 1'b1; sda_c = 1'b1; end
        endcase
        scl_o = scl_c;
        sda_o = sda_c;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            prer     <= 16'hFFFF;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sh       <= 8'h00;
            cnt      <= 16'd0;
            bitn     <= 4'd0;
            sbit     <= 1'b0;
            cr_sto   <= 1'b0;
            cr_rd    <= 1'b0;
            cr_wr    <= 1'b0;
            cr_ackb  <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            iflag    <= 1'b0;
            sda_prev <= 1'b1;
            scl_prev <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            ack_o    <= 1'b0;
            sda_prev <= sda_i;
            scl_prev <= scl_i;

            if (start_seen)
                busy <= 1'b1;
            else if (stop_seen)
                busy <= 1'b0;

            // prescaler: a tick every P = PRER+1 cycles while a command is active
            if (tick || !active || ((state == S_RS_B || state == S_B_HI || state == S_STO_B) && !scl_i))
                cnt <= prer;
            else
                cnt <= cnt - 16'd1;

            // register bus access, processed exactly once
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                case (adr_i)
                    3'd0: dat_o <= prer[7:0];
                    3'd1: dat_o <= prer[15:8];
                    3'd2: dat_o <= ctr;
                    3'd3: dat_o <= rxr;
                    3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
                    default: dat_o <= 8'h00;
                endcase

                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'd0};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0])
                                iflag <= 1'b0;
                            if (ctr[7] && dat_i[7])
                                al <= 1'b0;
                            if (ctr[7] && !active && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                                cr_sto  <= dat_i[6];
                                cr_rd   <= dat_i[5];
                                cr_wr   <= dat_i[4];
                                cr_ackb <= dat_i[3];
                                bitn    <= 4'd0;
                                sh      <= txr;
                                if (dat_i[5] || dat_i[4])
                                    tip <= 1'b1;
                                if (dat_i[7])
                                    state <= (state == S_HOLD) ? S_RS_A : S_RS_B;
                                else if (dat_i[5] || dat_i[4])
                                    state <= S_B_LO;
                                else
                                    state <= S_STO_A;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // command engine
            if (active && stop_seen && !stop_gen) begin
                // foreign STOP during a command: arbitration lost
                al     <= 1'b1;
                iflag  <= 1'b1;
                tip    <= 1'b0;
                state  <= S_IDLE;
            end else begin
                case (state)
                    S_RS_A: begin
                        if (tick) state <= S_RS_B;
                    end
                    S_RS_B: begin
                        if (tick && scl_i) state <= S_RS_C;
                    end
                    S_RS_C: begin
                        if (tick) state <= S_RS_D;
                    end
                    S_RS_D: begin
                        if (tick) begin
                            if (cr_rd || cr_wr)
                                state <= S_B_LO;
                            else if (cr_sto)
                                state <= S_STO_A;
                            else begin
                                state <= S_HOLD;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                            end
                        end
                    end
                    S_B_LO: begin
                        if (tick) state <= S_B_HI;
                    end
                    S_B_HI: begin
                        if (tick && scl_i) state <= S_B_SMP;
                    end
                    S_B_SMP: begin
                        if (tick) begin
                            sbit <= sda_i;
                            if (bitn == 4'd8 && cr_wr)
                                rxack <= sda_i;
                            if (arb_chk && sda_c && !sda_i) begin
                                al    <= 1'b1;
                                iflag <= 1'b1;
                                tip   <= 1'b0;
                                state <= S_IDLE;
                            end else begin
                                state <= S_B_END;
                            end
                        end
                    end
                    S_B_END: begin
                        if (tick) begin
                            if (bitn != 4'd8) begin
                                sh   <= {sh[6:0], sbit};
                                bitn <= bitn + 4'd1;
                                state <= S_B_LO;
                            end else begin
                                bitn <= 4'd0;
                                if (cr_rd)
                                    rxr <= sh;
                                if (cr_sto) begin
                                    state <= S_STO_A;
                                end else begin
                                    state <= S_HOLD;
                                    tip   <= 1'b0;
                                    iflag <= 1'b1;
                                end
                            end
                        end
                    end
                    S_STO_A: begin
                        if (tick) state <= S_STO_B;
                    end
                    S_STO_B: begin
                        if (tick && scl_i) state <= S_STO_C;
                    end
                    S_STO_C: begin
                        if (tick) begin
                            state <= S_IDLE;
                            tip   <= 1'b0;
                            iflag <= 1'b1;
                        end
                    end
                    default: ; // S_IDLE, S_HOLD: wait for a bus command
                endcase
            end
        end
    end

endmodule
