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

    state_t      state;
    logic [1:0]  q;
    logic [3:0]  bitcnt;
    logic [15:0] prer;
    logic        en_r, ien_r;
    logic [7:0]  txr, rxr, shreg;
    logic        cmd_wr, cmd_rd, cmd_sto, cmd_ack;
    logic        if_r, al_r, rxack_r, busy_r;
    logic [15:0] cnt;
    logic        prev_scl, prev_sda;
    logic        adv, tick, stop_det, chk_lost, arb_lost, bit_out, tip;
    logic [7:0]  rd_val;

    assign tip      = (state != S_IDLE);
    assign adv      = !scl_o || scl_i;
    assign tick     = tip && adv && (cnt == prer);
    assign stop_det = scl_i && prev_scl && !prev_sda && sda_i;
    assign bit_out  = (bitcnt == 4'd8) ? (cmd_rd ? cmd_ack : 1'b1)
                                       : (cmd_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1);

    assign chk_lost = (state == S_BYTE) && q[1] && sda_o && !sda_i && scl_i &&
                      ((cmd_wr && (bitcnt != 4'd8)) || (cmd_rd && (bitcnt == 4'd8) && cmd_ack));
    assign arb_lost = ((state == S_START) || (state == S_BYTE)) && (stop_det || chk_lost);

    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en_r, ien_r, 6'b0};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack_r, busy_r, al_r, 3'b0, tip, if_r};
            default: rd_val = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer     <= 16'hFFFF;
            en_r     <= 1'b0;
            ien_r    <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            state    <= S_IDLE;
            q        <= 2'd0;
            bitcnt   <= 4'd0;
            cnt      <= 16'd0;
            cmd_wr   <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_ack  <= 1'b0;
            if_r     <= 1'b0;
            al_r     <= 1'b0;
            rxack_r  <= 1'b0;
            busy_r   <= 1'b0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            inta_o   <= 1'b0;
        end else begin
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            inta_o   <= ien_r & if_r;

            // bus busy tracking (START / STOP on the bus)
            if (scl_i && prev_scl && prev_sda && !sda_i)
                busy_r <= 1'b1;
            else if (scl_i && prev_scl && !prev_sda && sda_i)
                busy_r <= 1'b0;

            // register access
            ack_o <= 1'b0;
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                dat_o <= rd_val;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en_r  <= dat_i[7];
                            ien_r <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0])
                                if_r <= 1'b0;
                            if (en_r && (state == S_IDLE) &&
                                (dat_i[7] || dat_i[6] || dat_i[5] || dat_i[4])) begin
                                cmd_wr  <= dat_i[4];
                                cmd_rd  <= dat_i[5];
                                cmd_sto <= dat_i[6];
                                cmd_ack <= dat_i[3];
                                q       <= 2'd0;
                                bitcnt  <= 4'd0;
                                if (dat_i[7]) begin
                                    state <= S_START;
                                    sda_o <= 1'b1;
                                    al_r  <= 1'b0;
                                end else if (dat_i[4] || dat_i[5]) begin
                                    state <= S_BYTE;
                                end else begin
                                    state <= S_STOP;
                                    scl_o <= 1'b0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // clock prescaler counter
            if (state == S_IDLE)
                cnt <= 16'd0;
            else if (adv)
                cnt <= tick ? 16'd0 : cnt + 16'd1;

            // command sequencer (placed after register access so completion wins)
            if (state != S_IDLE) begin
                if (arb_lost) begin
                    state <= S_IDLE;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    al_r  <= 1'b1;
                    if_r  <= 1'b1;
                end else if (tick) begin
                    case (state)
                        S_START: begin
                            case (q)
                                2'd0: begin q <= 2'd1; scl_o <= 1'b1; end
                                2'd1: begin q <= 2'd2; sda_o <= 1'b0; end
                                2'd2: begin q <= 2'd3; scl_o <= 1'b0; end
                                default: begin
                                    state  <= S_BYTE;
                                    q      <= 2'd0;
                                    bitcnt <= 4'd0;
                                end
                            endcase
                        end
                        S_BYTE: begin
                            case (q)
                                2'd0: begin
                                    q     <= 2'd1;
                                    sda_o <= bit_out;
                                end
                                2'd1: begin
                                    q     <= 2'd2;
                                    scl_o <= 1'b1;
                                end
                                2'd2: begin
                                    q <= 2'd3;
                                    if (bitcnt == 4'd8) begin
                                        rxack_r <= sda_i;
                                    end else if (!cmd_wr) begin
                                        shreg <= {shreg[6:0], sda_i};
                                        if (bitcnt == 4'd7)
                                            rxr <= {shreg[6:0], sda_i};
                                    end
                                end
                                default: begin
                                    q     <= 2'd0;
                                    scl_o <= 1'b0;
                                    if (bitcnt == 4'd8) begin
                                        bitcnt <= 4'd0;
                                        if (cmd_sto) begin
                                            state <= S_STOP;
                                        end else begin
                                            state <= S_IDLE;
                                            if_r  <= 1'b1;
                                        end
                                    end else begin
                                        bitcnt <= bitcnt + 4'd1;
                                    end
                                end
                            endcase
                        end
                        default: begin // S_STOP
                            case (q)
                                2'd0: begin q <= 2'd1; sda_o <= 1'b0; end
                                2'd1: begin q <= 2'd2; scl_o <= 1'b1; end
                                2'd2: begin q <= 2'd3; sda_o <= 1'b1; end
                                default: begin
                                    state <= S_IDLE;
                                    if_r  <= 1'b1;
                                end
                            endcase
                        end
                    endcase
                end
            end
        end
    end

endmodule
