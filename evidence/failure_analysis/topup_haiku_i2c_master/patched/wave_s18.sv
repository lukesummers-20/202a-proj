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

    typedef enum logic [2:0] {S_IDLE, S_START, S_BIT, S_ACK, S_STOP, S_HOLD} st_t;

    st_t        state;
    logic [15:0] prer;
    logic [15:0] pcnt;
    logic        en, ien;
    logic        do_sta, do_sto, do_rd, do_wr, do_ack;
    logic        hold, hold_sda;
    logic        iflag, al, busy, rxack;
    logic        prev_scl, prev_sda;
    logic [7:0]  txr, rxr, rxsh;
    logic [1:0]  q;
    logic [2:0]  bitn;
    logic        tip, done, samp, cr_wr, cmd_acc;
    logic        start_det, stop_det, lost, lost_bit, lost_ack, lost_stop;
    logic        v_bit;
    logic [7:0]  rd_mux;

    assign tip    = (state != S_IDLE);
    assign v_bit  = txr[~bitn];
    assign cr_wr  = cyc_i && stb_i && !ack_o && we_i && (adr_i == 3'd4);
    assign cmd_acc = cr_wr && en && (state == S_IDLE) &&
                     (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]) &&
                     (dat_i[7] | hold);

    assign start_det = prev_sda && !sda_i && scl_i && prev_scl;
    assign stop_det  = !prev_sda && sda_i && scl_i && prev_scl;

    assign done    = (state != S_IDLE) && (pcnt == prer) && !(scl_o && !scl_i);
    assign samp    = done && (q == 2'd3);

    assign lost_stop = (state != S_STOP) && stop_det;
    assign lost_bit  = (state == S_BIT) && do_wr && v_bit && samp && !sda_i;
    assign lost_ack  = (state == S_ACK) && !do_wr && do_ack && samp && !sda_i;
    assign lost      = (state != S_IDLE) && (lost_stop || lost_bit || lost_ack);

    // Line drivers (combinational from state registers)
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;
        case (state)
            S_IDLE: begin
                scl_o = ~hold;
                sda_o = hold ? hold_sda : 1'b1;
            end
            S_START: begin
                scl_o = (q == 2'd1) || (q == 2'd2);
                sda_o = ~q[1];
            end
            S_BIT: begin
                scl_o = q[1];
                sda_o = do_rd ? 1'b1 : v_bit;
            end
            S_ACK: begin
                scl_o = q[1];
                sda_o = do_wr ? 1'b1 : do_ack;
            end
            S_STOP: begin
                scl_o = (q != 2'd0);
                sda_o = q[1];
            end
            S_HOLD: begin
                scl_o = 1'b0;
                sda_o = do_wr ? 1'b1 : do_ack;
            end
            default: begin
                scl_o = 1'b1;
                sda_o = 1'b1;
            end
        endcase
    end

    assign inta_o = iflag & ien;

    // Register read mux
    always_comb begin
        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = {en, ien, 6'b000000};
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_mux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            rxsh     <= 8'h00;
            q        <= 2'd0;
            bitn     <= 3'd0;
            pcnt     <= 16'd0;
            state    <= S_IDLE;
            do_sta   <= 1'b0;
            do_sto   <= 1'b0;
            do_rd    <= 1'b0;
            do_wr    <= 1'b0;
            do_ack   <= 1'b0;
            hold     <= 1'b0;
            hold_sda <= 1'b1;
            iflag    <= 1'b0;
            al       <= 1'b0;
            busy     <= 1'b0;
            rxack    <= 1'b0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            // ---------------- Bus interface ----------------
            ack_o <= 1'b0;
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                dat_o <= rd_mux;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) iflag <= 1'b0;
                        end
                        default: ;
                    endcase
                end
            end

            // ---------------- Core ----------------
            if (cmd_acc) begin
                if (dat_i[7]) begin
                    state <= S_START;
                    q     <= hold ? 2'd0 : 2'd1;
                end else if (dat_i[4] | dat_i[5]) begin
                    state <= S_BIT;
                    q     <= 2'd0;
                    bitn  <= 3'd0;
                end else begin
                    state <= S_STOP;
                    q     <= 2'd0;
                end
                do_sta <= dat_i[7];
                do_sto <= dat_i[6];
                do_rd  <= dat_i[5];
                do_wr  <= dat_i[4];
                do_ack <= dat_i[3];
                if (dat_i[7]) al <= 1'b0;
            end else if (state != S_IDLE) begin
                if (lost) begin
                    state <= S_IDLE;
                    hold  <= 1'b0;
                    al    <= 1'b1;
                    iflag <= 1'b1;
                end else if (done) begin
                    case (state)
                        S_START: begin
                            if (q == 2'd3) begin
                                if (do_wr | do_rd) begin
                                    state <= S_BIT;
                                    q     <= 2'd0;
                                    bitn  <= 3'd0;
                                end else if (do_sto) begin
                                    state <= S_STOP;
                                    q     <= 2'd0;
                                end else begin
                                    state    <= S_IDLE;
                                    iflag    <= 1'b1;
                                    hold     <= 1'b1;
                                    hold_sda <= 1'b1;
                                end
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_BIT: begin
                            if (q == 2'd3) begin
                                if (do_rd) rxsh <= {rxsh[6:0], sda_i};
                                if (bitn == 3'd7) begin
                                    state <= S_ACK;
                                    q     <= 2'd0;
                                end else begin
                                    bitn <= bitn + 3'd1;
                                    q    <= 2'd0;
                                end
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_ACK: begin
                            if (q == 2'd3) begin
                                if (do_wr) rxack <= sda_i;
                                if (do_rd) rxr   <= rxsh;
                                if (do_sto) begin
                                    state <= S_STOP;
                                    q     <= 2'd0;
                                end else begin
                                    state <= S_HOLD;
                                    q     <= 2'd0;
                                end
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_STOP: begin
                            if (q == 2'd3) begin
                                state <= S_IDLE;
                                iflag <= 1'b1;
                                hold  <= 1'b0;
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_HOLD: begin
                            state    <= S_IDLE;
                            iflag    <= 1'b1;
                            hold     <= 1'b1;
                            hold_sda <= do_wr ? 1'b1 : do_ack;
                        end
                        default: state <= S_IDLE;
                    endcase
                end
            end

            // Prescaler: one quarter phase lasts PRER+1 clk cycles,
            // counted only while the clock line is actually high when released.
            if ((state == S_IDLE) || done || (scl_o && !scl_i))
                pcnt <= 16'd0;
            else
                pcnt <= pcnt + 16'd1;

            // Bus activity tracking
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;
        end
    end

endmodule
