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
        S_B0, S_B1, S_B2, S_B3,
        S_SP0, S_SP1, S_SP2, S_SP3
    } state_t;

    state_t state;

    logic [15:0] prer, cnt;
    logic        en, ien;
    logic [7:0]  txr, rxr, sr, rsh;
    logic        c_wr, c_rd, c_sto, c_ack;
    logic [3:0]  bitc;
    logic        if_f, tip, al, busy, rxack;
    logic        scl_q, sda_q;

    logic access;
    logic tick, stretch, start_det, stop_det;
    logic in_sp, in_run, arb_chk, abort_stop, lost, done, new_cmd;
    logic [7:0] sr_val;
    logic       data_bit;

    assign access = cyc_i & stb_i & ~ack_o;
    assign tick   = (cnt == 16'd0);
    assign stretch = ((state == S_ST1) || (state == S_B2) || (state == S_SP2)) && !scl_i;

    assign start_det = scl_i & scl_q & ~sda_i &  sda_q;
    assign stop_det  = scl_i & scl_q &  sda_i & ~sda_q;

    assign in_sp  = (state == S_SP0) || (state == S_SP1) || (state == S_SP2) || (state == S_SP3);
    assign in_run = (state != S_IDLE);

    assign arb_chk = ((state == S_B2) || (state == S_B3)) && scl_i && sda_o && !sda_i &&
                     ((c_wr && !bitc[3]) || (c_rd && bitc[3]));
    assign abort_stop = in_run && !in_sp && stop_det;
    assign lost = arb_chk | abort_stop;

    assign done = !lost && (((state == S_B3) && tick && bitc[3] && !c_sto) ||
                            ((state == S_SP3) && tick));

    assign new_cmd = access && we_i && (adr_i == 3'd4) && en && (state == S_IDLE) &&
                     (dat_i[6] | dat_i[5] | dat_i[4]);

    assign sr_val = {rxack, busy, al, 3'b000, tip, if_f};

    // value to drive on SDA for the bit about to be clocked
    always_comb begin
        if (c_wr)
            data_bit = bitc[3] ? 1'b1 : sr[7];
        else
            data_bit = bitc[3] ? c_ack : 1'b1;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            prer   <= 16'hFFFF;
            cnt    <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sr     <= 8'h00;
            rsh    <= 8'h00;
            c_wr   <= 1'b0;
            c_rd   <= 1'b0;
            c_sto  <= 1'b0;
            c_ack  <= 1'b0;
            bitc   <= 4'd0;
            if_f   <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            scl_q  <= scl_i;
            sda_q  <= sda_i;
            ack_o  <= access;
            inta_o <= if_f & ien;

            // prescale counter
            if ((state == S_IDLE) || stretch || tick)
                cnt <= prer;
            else
                cnt <= cnt - 16'd1;

            // bus busy tracking
            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;

            // register read
            if (access && !we_i) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= {en, ien, 6'b000000};
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= sr_val;
                    default: dat_o <= 8'h00;
                endcase
            end

            // register write
            if (access && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    default: ;
                endcase
            end

            // interrupt flag
            if (done || lost)
                if_f <= 1'b1;
            else if (access && we_i && (adr_i == 3'd4) && dat_i[0])
                if_f <= 1'b0;

            // state machine
            if (lost) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                tip   <= 1'b0;
                al    <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (new_cmd) begin
                            c_wr  <= dat_i[4];
                            c_rd  <= dat_i[5];
                            c_sto <= dat_i[6];
                            c_ack <= dat_i[3];
                            sr    <= txr;
                            bitc  <= 4'd0;
                            tip   <= dat_i[4] | dat_i[5];
                            if (dat_i[7]) begin
                                al    <= 1'b0;
                                sda_o <= 1'b1;
                                state <= S_ST0;
                            end else if (dat_i[4] | dat_i[5]) begin
                                state <= S_B0;
                            end else begin
                                state <= S_SP0;
                            end
                        end
                    end
                    S_ST0: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= S_ST1;
                        end
                    end
                    S_ST1: begin
                        if (tick && scl_i) begin
                            sda_o <= 1'b0;
                            state <= S_ST2;
                        end
                    end
                    S_ST2: begin
                        if (tick) begin
                            scl_o <= 1'b0;
                            state <= S_ST3;
                        end
                    end
                    S_ST3, S_B0: begin
                        if (tick) begin
                            sda_o <= data_bit;
                            if (c_wr && !bitc[3])
                                sr <= {sr[6:0], 1'b0};
                            state <= S_B1;
                        end
                    end
                    S_B1: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= S_B2;
                        end
                    end
                    S_B2: begin
                        if (tick && scl_i)
                            state <= S_B3;
                    end
                    S_B3: begin
                        if (tick) begin
                            if (c_rd && !bitc[3])
                                rsh <= {rsh[6:0], sda_i};
                            if (c_wr && bitc[3])
                                rxack <= sda_i;
                            scl_o <= 1'b0;
                            if (bitc[3]) begin
                                if (c_sto)
                                    state <= S_SP0;
                                else
                                    state <= S_IDLE;
                            end else begin
                                bitc  <= bitc + 4'd1;
                                state <= S_B0;
                            end
                        end
                    end
                    S_SP0: begin
                        if (tick) begin
                            sda_o <= 1'b0;
                            state <= S_SP1;
                        end
                    end
                    S_SP1: begin
                        if (tick) begin
                            scl_o <= 1'b1;
                            state <= S_SP2;
                        end
                    end
                    S_SP2: begin
                        if (tick && scl_i) begin
                            sda_o <= 1'b1;
                            state <= S_SP3;
                        end
                    end
                    S_SP3: begin
                        if (tick)
                            state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase

                if (done) begin
                    tip <= 1'b0;
                    if (c_rd)
                        rxr <= rsh;
                end
            end
        end
    end

endmodule
