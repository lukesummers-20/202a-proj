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

    typedef enum logic [1:0] {
        S_IDLE  = 2'd0,
        S_START = 2'd1,
        S_BIT   = 2'd2,
        S_STOP  = 2'd3
    } state_t;

    state_t      state;
    logic [1:0]  sub;
    logic [15:0] cnt;
    logic [3:0]  bitn;
    logic        hold;
    logic        c_sto, c_wr, c_rd, c_ack;
    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, shreg;
    logic        rxack, busy, al, tip, iflag;
    logic        prev_scl, prev_sda;
    logic        acc, cr_wr, cmd_go;
    logic [7:0]  rd_val;
    logic        wait_sub, step_end, start_det, stop_det, lost_now;

    // ---------------------------------------------------------------
    // Bus access handling
    // ---------------------------------------------------------------
    assign acc    = cyc_i & stb_i & ~ack_o;
    assign cr_wr  = acc & we_i & (adr_i == 3'd4);
    assign cmd_go = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]);

    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en, ien, 6'b0};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b0, tip, iflag};
            default: rd_val = 8'h00;
        endcase
    end

    // ---------------------------------------------------------------
    // Bus condition detection
    // ---------------------------------------------------------------
    assign start_det = scl_i & prev_scl & ~sda_i & prev_sda;
    assign stop_det  = scl_i & prev_scl & sda_i & ~prev_sda;

    // ---------------------------------------------------------------
    // Step timing
    // ---------------------------------------------------------------
    assign wait_sub = ((state == S_START || state == S_BIT) && sub == 2'd1) ||
                      (state == S_STOP && sub == 2'd2);
    assign step_end = (cnt == prer) && (!wait_sub || scl_i);

    assign lost_now = ((state == S_START || state == S_BIT) && stop_det) ||
                      (state == S_BIT && sub == 2'd2 && step_end &&
                       ((c_wr && bitn < 4'd8 && shreg[7] && !sda_i) ||
                        (c_rd && bitn == 4'd8 && c_ack && !sda_i)));

    // ---------------------------------------------------------------
    // Bus line outputs (combinational from state)
    // ---------------------------------------------------------------
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;
        case (state)
            S_IDLE: begin
                scl_o = ~hold;
                sda_o = 1'b1;
            end
            S_START: begin
                case (sub)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b1; end
                    2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b0; sda_o = 1'b0; end
                endcase
            end
            S_BIT: begin
                scl_o = (sub == 2'd1) || (sub == 2'd2);
                if (bitn == 4'd8)
                    sda_o = c_wr ? 1'b1 : c_ack;
                else
                    sda_o = c_wr ? shreg[7] : 1'b1;
            end
            S_STOP: begin
                case (sub)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
                    2'd1:    begin scl_o = 1'b0; sda_o = 1'b0; end
                    2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b1; sda_o = 1'b1; end
                endcase
            end
            default: begin
                scl_o = 1'b1;
                sda_o = 1'b1;
            end
        endcase
    end

    always_comb begin
        inta_o = iflag & ien;
    end

    // ---------------------------------------------------------------
    // Sequential logic
    // ---------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            iflag    <= 1'b0;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            state    <= S_IDLE;
            sub      <= 2'd0;
            cnt      <= 16'd0;
            bitn     <= 4'd0;
            hold     <= 1'b0;
            c_sto    <= 1'b0;
            c_wr     <= 1'b0;
            c_rd     <= 1'b0;
            c_ack    <= 1'b0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            ack_o    <= acc;
            prev_scl <= scl_i;
            prev_sda <= sda_i;

            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;

            if (acc) begin
                dat_o <= rd_val;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        default: ;
                    endcase
                end
            end

            // IACK (may be combined with a command; command completion below wins)
            if (cr_wr && dat_i[0])
                iflag <= 1'b0;

            if (cmd_go) begin
                c_sto <= dat_i[6];
                c_rd  <= dat_i[5];
                c_wr  <= dat_i[4];
                c_ack <= dat_i[3];
                bitn  <= 4'd0;
                cnt   <= 16'd0;
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                if (dat_i[7]) begin
                    state <= S_START;
                    sub   <= hold ? 2'd0 : 2'd1;
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= S_BIT;
                    sub   <= 2'd0;
                end else begin
                    state <= S_STOP;
                    sub   <= hold ? 2'd1 : 2'd0;
                end
                if (dat_i[4]) shreg <= txr;
            end else if (state != S_IDLE) begin
                if (lost_now) begin
                    state <= S_IDLE;
                    hold  <= 1'b0;
                    tip   <= 1'b0;
                    al    <= 1'b1;
                    iflag <= 1'b1;
                    sub   <= 2'd0;
                end else if (step_end) begin
                    case (state)
                        S_START: begin
                            if (sub == 2'd3) begin
                                hold <= 1'b1;
                                if (c_wr | c_rd) begin
                                    state <= S_BIT;
                                    sub   <= 2'd0;
                                    bitn  <= 4'd0;
                                end else begin
                                    state <= S_IDLE;
                                    tip   <= 1'b0;
                                    iflag <= 1'b1;
                                end
                            end else begin
                                sub <= sub + 2'd1;
                            end
                        end

                        S_BIT: begin
                            case (sub)
                                2'd0, 2'd1: sub <= sub + 2'd1;
                                2'd2: begin
                                    if (c_wr && bitn == 4'd8)
                                        rxack <= sda_i;
                                    if (c_rd && bitn < 4'd8)
                                        shreg <= {shreg[6:0], sda_i};
                                    sub <= 2'd3;
                                end
                                default: begin
                                    sub  <= 2'd0;
                                    bitn <= bitn + 4'd1;
                                    if (c_wr && bitn < 4'd8)
                                        shreg <= {shreg[6:0], 1'b0};
                                    if (bitn == 4'd8) begin
                                        if (c_rd) rxr <= shreg;
                                        if (c_sto) begin
                                            state <= S_STOP;
                                            sub   <= 2'd1;
                                        end else begin
                                            state <= S_IDLE;
                                            hold  <= 1'b1;
                                            tip   <= 1'b0;
                                            iflag <= 1'b1;
                                            if (c_rd)
                                                rxr <= shreg;
                                        end
                                    end
                                end
                            endcase
                        end

                        S_STOP: begin
                            if (sub == 2'd3) begin
                                state <= S_IDLE;
                                hold  <= 1'b0;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                                sub   <= 2'd0;
                            end else begin
                                sub <= sub + 2'd1;
                            end
                        end

                        default: begin
                            state <= S_IDLE;
                        end
                    endcase
                end
            end

            // Step timer
            if (cmd_go || state == S_IDLE || step_end)
                cnt <= 16'd0;
            else if (!wait_sub || scl_i)
                cnt <= cnt + 16'd1;
        end
    end

endmodule
