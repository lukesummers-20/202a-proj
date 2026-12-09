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

    typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP} state_t;

    state_t      state;
    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr, shreg, sr;
    logic [15:0] cnt;
    logic [1:0]  qc;
    logic [2:0]  bcnt;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        tip, iflag, al, busy, rxack, sda_prev;
    logic        acc, cmd_go, adv, bus_start_det, bus_stop_det, lost;
    logic        arb_bit, arb_ack, lost_stop;
    logic        en, ien;

    assign en  = ctr[7];
    assign ien = ctr[6];
    assign sr  = {rxack, busy, al, 3'b000, tip, iflag};

    // access accepted on this edge (one cycle per access)
    assign acc    = cyc_i & stb_i & ~ack_o;
    assign cmd_go = acc & we_i & (adr_i == 3'd4) &
                    (dat_i[6] | dat_i[5] | dat_i[4]) & en & (state == S_IDLE);

    // quarter-phase advance: a tick every PRER+1 clocks; in the high phase
    // (qc==1) wait until the clock line is actually high (clock stretching)
    assign adv = (cnt == 16'd0) && ((qc != 2'd1) || scl_i);

    assign bus_start_det = scl_i & ~sda_i & sda_prev;
    assign bus_stop_det  = scl_i & sda_i & ~sda_prev;

    assign arb_bit  = (state == S_BIT) & ~c_rd & ((qc == 2'd1) || (qc == 2'd2)) &
                      scl_i & sda_o & ~sda_i;
    assign arb_ack  = (state == S_ACK) & c_rd & ((qc == 2'd1) || (qc == 2'd2)) &
                      scl_i & sda_o & ~sda_i;
    assign lost_stop = (state != S_IDLE) & (state != S_STOP) & bus_stop_det;
    assign lost     = arb_bit | arb_ack | lost_stop;

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            prer     <= 16'hFFFF;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            cnt      <= 16'd0;
            qc       <= 2'd0;
            bcnt     <= 3'd0;
            c_sta    <= 1'b0;
            c_sto    <= 1'b0;
            c_rd     <= 1'b0;
            c_wr     <= 1'b0;
            c_ack    <= 1'b0;
            tip      <= 1'b0;
            iflag    <= 1'b0;
            al       <= 1'b0;
            busy     <= 1'b0;
            rxack    <= 1'b0;
            sda_prev <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            inta_o   <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            sda_prev <= sda_i;
            ack_o    <= acc;
            inta_o   <= iflag & ien;

            // read mux
            if (acc) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= ctr;
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= sr;
                    default: dat_o <= 8'h00;
                endcase
            end

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                    3'd3: txr        <= dat_i;
                    3'd4: if (dat_i[0]) iflag <= 1'b0;
                    default: ;
                endcase
            end

            // bus busy tracking
            if (bus_stop_det)       busy <= 1'b0;
            else if (bus_start_det) busy <= 1'b1;

            if (cmd_go) begin
                tip   <= 1'b1;
                c_sta <= dat_i[7];
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                shreg <= txr;
                cnt   <= prer;
                qc    <= 2'd0;
                bcnt  <= 3'd0;
                if (dat_i[7]) begin
                    state <= S_START;
                    sda_o <= 1'b1;
                    al    <= 1'b0;
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= S_BIT;
                    scl_o <= 1'b0;
                    sda_o <= dat_i[4] ? txr[7] : 1'b1;
                end else begin
                    state <= S_STOP;
                    scl_o <= 1'b0;
                    sda_o <= 1'b0;
                end
            end else if (state != S_IDLE) begin
                if (lost) begin
                    state <= S_IDLE;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    tip   <= 1'b0;
                    al    <= 1'b1;
                    iflag <= 1'b1;
                end else if (adv) begin
                    cnt <= prer;
                    case (state)
                        S_START: begin
                            case (qc)
                                2'd0: scl_o <= 1'b1;
                                2'd1: sda_o <= 1'b0;
                                2'd2: scl_o <= 1'b0;
                                default: begin
                                    if (c_rd | c_wr) begin
                                        state <= S_BIT;
                                        qc    <= 2'd0;
                                        bcnt  <= 3'd0;
                                        sda_o <= c_wr ? shreg[7] : 1'b1;
                                    end else if (c_sto) begin
                                        state <= S_STOP;
                                        qc    <= 2'd0;
                                        sda_o <= 1'b0;
                                        scl_o <= 1'b0;
                                    end else begin
                                        state <= S_IDLE;
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                    end
                                end
                            endcase
                            if (qc != 2'd3) qc <= qc + 2'd1;
                        end

                        S_BIT: begin
                            case (qc)
                                2'd0: begin scl_o <= 1'b1; qc <= 2'd1; end
                                2'd1: qc <= 2'd2;
                                2'd2: begin
                                    qc <= 2'd3;
                                    if (c_rd) shreg <= {shreg[6:0], sda_i};
                                end
                                default: begin
                                    scl_o <= 1'b0;
                                    if (bcnt == 3'd7) begin
                                        state <= S_ACK;
                                        qc    <= 2'd0;
                                        sda_o <= c_rd ? c_ack : 1'b1;
                                        if (c_rd) rxr <= shreg;
                                    end else begin
                                        qc    <= 2'd0;
                                        bcnt  <= bcnt + 3'd1;
                                        sda_o <= c_rd ? 1'b1 : shreg[3'd6 - bcnt];
                                    end
                                end
                            endcase
                        end

                        S_ACK: begin
                            case (qc)
                                2'd0: begin scl_o <= 1'b1; qc <= 2'd1; end
                                2'd1: qc <= 2'd2;
                                2'd2: begin
                                    qc <= 2'd3;
                                    if (!c_rd) rxack <= sda_i;
                                end
                                default: begin
                                    scl_o <= 1'b0;
                                    if (c_sto) begin
                                        state <= S_STOP;
                                        qc    <= 2'd0;
                                        sda_o <= 1'b0;
                                    end else begin
                                        state <= S_IDLE;
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                    end
                                end
                            endcase
                        end

                        S_STOP: begin
                            case (qc)
                                2'd0: begin scl_o <= 1'b1; qc <= 2'd1; end
                                2'd1: begin sda_o <= 1'b1; qc <= 2'd2; end
                                default: begin
                                    state <= S_IDLE;
                                    tip   <= 1'b0;
                                    iflag <= 1'b1;
                                    busy  <= 1'b0;
                                end
                            endcase
                        end

                        default: state <= S_IDLE;
                    endcase
                end else if (qc == 2'd1 && !scl_i) begin cnt <= prer;
                end else if (cnt != 16'd0) begin
                    cnt <= cnt - 16'd1;
                end
            end
        end
    end

endmodule
