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

    typedef enum logic [2:0] {S_IDLE, S_START, S_WBIT, S_RBIT, S_STOP} state_t;

    state_t      state;
    logic [1:0]  ph;
    logic [3:0]  bc;
    logic [15:0] prer, cnt;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic        rxack, busy, al, tip, ifl;
    logic        scl_q, sda_q;

    logic        access, cr_wr, cmd_bits, cmd_go;
    logic        start_det, stop_det, stretch, tick, arb_en, arb_lost, active;
    logic [7:0]  rdata;

    always_comb begin
        access    = cyc_i && stb_i && !ack_o;
        cr_wr     = access && we_i && (adr_i == 3'd4);
        cmd_bits  = dat_i[6] | dat_i[5] | dat_i[4];
        cmd_go    = cr_wr && cmd_bits && en && (state == S_IDLE);
        active    = (state != S_IDLE);
        start_det = scl_i && scl_q && !sda_i && sda_q;
        stop_det  = scl_i && scl_q && sda_i && !sda_q;
        stretch   = scl_o && !scl_i;
        tick      = active && (cnt == 16'd0) && !stretch;
        arb_en    = ((state == S_WBIT) && (bc < 4'd8)) ||
                    ((state == S_RBIT) && (bc == 4'd8) && c_ack);
        arb_lost  = active &&
                    ((arb_en && sda_o && scl_o && scl_i && scl_q && !sda_i) ||
                     (stop_det && (state != S_STOP)));
        inta_o    = ifl && ien;
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            ph    <= 2'd0;
            bc    <= 4'd0;
            prer  <= 16'hFFFF;
            cnt   <= 16'hFFFF;
            en    <= 1'b0;
            ien   <= 1'b0;
            txr   <= 8'h00;
            rxr   <= 8'h00;
            sh    <= 8'h00;
            c_sto <= 1'b0;
            c_rd  <= 1'b0;
            c_wr  <= 1'b0;
            c_ack <= 1'b0;
            rxack <= 1'b0;
            busy  <= 1'b0;
            al    <= 1'b0;
            tip   <= 1'b0;
            ifl   <= 1'b0;
            scl_q <= 1'b1;
            sda_q <= 1'b1;
            scl_o <= 1'b1;
            sda_o <= 1'b1;
            dat_o <= 8'h00;
            ack_o <= 1'b0;
        end else begin
            ack_o <= access;
            scl_q <= scl_i;
            sda_q <= sda_i;

            // prescale counter
            if (!active || stretch || cnt == 16'd0) cnt <= prer;
            else                                     cnt <= cnt - 16'd1;

            // bus busy tracking
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register access
            if (access) begin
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

            // CR write: interrupt acknowledge
            if (cr_wr && !(cmd_bits && !en)) begin
                if (dat_i[0]) ifl <= 1'b0;
            end

            // command start
            if (cmd_go) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                sh    <= txr;
                ph    <= 2'd0;
                bc    <= 4'd0;
                tip   <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7])      state <= S_START;
                else if (dat_i[4]) state <= S_WBIT;
                else if (dat_i[5]) state <= S_RBIT;
                else               state <= S_STOP;
            end

            // core
            if (arb_lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= S_IDLE;
                ph    <= 2'd0;
                bc    <= 4'd0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end else if (tick) begin
                ph <= ph + 2'd1;
                case (state)
                    S_START: begin
                        case (ph)
                            2'd0: sda_o <= 1'b1;
                            2'd1: scl_o <= 1'b1;
                            2'd2: sda_o <= 1'b0;
                            default: begin
                                scl_o <= 1'b0;
                                bc    <= 4'd0;
                                if (c_wr)      state <= S_WBIT;
                                else if (c_rd) state <= S_RBIT;
                                else           state <= S_STOP;
                            end
                        endcase
                    end
                    S_WBIT: begin
                        case (ph)
                            2'd0: begin
                                if (bc < 4'd8) begin
                                    sda_o <= sh[7];
                                    sh    <= {sh[6:0], 1'b0};
                                end else begin
                                    sda_o <= 1'b1;
                                end
                            end
                            2'd1: scl_o <= 1'b1;
                            2'd2: begin
                                if (bc == 4'd8) rxack <= sda_i;
                            end
                            default: begin
                                scl_o <= 1'b0;
                                if (bc == 4'd8) begin
                                    bc <= 4'd0;
                                    if (c_sto) state <= S_STOP;
                                    else begin
                                        state <= S_IDLE;
                                        tip   <= 1'b0;
                                        ifl   <= 1'b1;
                                    end
                                end else begin
                                    bc <= bc + 4'd1;
                                end
                            end
                        endcase
                    end
                    S_RBIT: begin
                        case (ph)
                            2'd0: sda_o <= (bc == 4'd8) ? c_ack : 1'b1;
                            2'd1: scl_o <= 1'b1;
                            2'd2: begin
                                if (bc < 4'd8) sh <= {sh[6:0], sda_i};
                            end
                            default: begin
                                scl_o <= 1'b0;
                                if (bc == 4'd8) begin
                                    bc  <= 4'd0;
                                    rxr <= sh;
                                    if (c_sto) state <= S_STOP;
                                    else begin
                                        state <= S_IDLE;
                                        tip   <= 1'b0;
                                        ifl   <= 1'b1;
                                    end
                                end else begin
                                    bc <= bc + 4'd1;
                                end
                            end
                        endcase
                    end
                    S_STOP: begin
                        case (ph)
                            2'd0: scl_o <= 1'b0;
                            2'd1: sda_o <= 1'b0;
                            2'd2: scl_o <= 1'b1;
                            default: begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                                tip   <= 1'b0;
                                ifl   <= 1'b1;
                            end
                        endcase
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
