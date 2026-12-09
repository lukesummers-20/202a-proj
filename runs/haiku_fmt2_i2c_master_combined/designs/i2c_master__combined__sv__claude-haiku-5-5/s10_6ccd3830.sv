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

    typedef enum logic [1:0] {S_IDLE, S_START, S_BIT, S_STOP} state_t;

    state_t      st;
    logic [2:0]  q;
    logic [3:0]  bitcnt;
    logic [7:0]  shreg;
    logic [15:0] pcnt;
    logic        held;

    logic [15:0] prer;
    logic        ctr_en, ctr_ien;
    logic [7:0]  txr, rxr;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        tip, al, iflag, rxack, busy;
    logic        prev_scl, prev_sda;

    logic scl_n, sda_n, targ, cond_ok, qdone, samp, arb_bad, lost_now;
    logic bus_start, bus_stop, acc;

    // ---------------- combinational sequencing ----------------
    always_comb begin
        scl_n = 1'b1;
        sda_n = sda_o;
        targ  = 1'b1;
        case (st)
            S_IDLE: begin
                scl_n = ~held;
                sda_n = held ? sda_o : 1'b1;
            end
            S_START: begin
                case (q)
                    3'd0: begin scl_n = 1'b0; sda_n = 1'b1; end
                    3'd1: begin scl_n = 1'b1; sda_n = 1'b1; end
                    3'd2: begin scl_n = 1'b1; sda_n = 1'b1; end
                    default: begin scl_n = 1'b1; sda_n = 1'b0; end
                endcase
            end
            S_BIT: begin
                scl_n = (q >= 3'd2);
                if (cmd_rd)
                    targ = (bitcnt < 4'd8) ? 1'b1 : ~cmd_ack;
                else
                    targ = (bitcnt < 4'd8) ? shreg[7] : 1'b1;
                sda_n = (q == 3'd0) ? sda_o : targ;
            end
            S_STOP: begin
                case (q)
                    3'd0: begin scl_n = 1'b0; sda_n = sda_o; end
                    3'd1: begin scl_n = 1'b0; sda_n = 1'b0; end
                    3'd2: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b1; sda_n = 1'b1; end
                endcase
            end
            default: begin
                scl_n = 1'b1;
                sda_n = 1'b1;
            end
        endcase
    end

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign cond_ok   = ~scl_n | scl_i;
    assign qdone     = (pcnt == prer) & cond_ok;
    assign samp      = (st == S_BIT) & (q == 3'd2) & qdone;
    assign arb_bad   = samp & ~sda_i &
                       (cmd_rd ? ((bitcnt == 4'd8) & cmd_ack)
                               : ((bitcnt < 4'd8) & shreg[7]));
    assign bus_start = scl_i & prev_scl & prev_sda & ~sda_i;
    assign bus_stop  = scl_i & prev_scl & ~prev_sda & sda_i;
    assign lost_now  = ((st == S_START) | (st == S_BIT)) & (bus_stop | arb_bad);

    always_comb begin
        inta_o = iflag & ctr_ien;
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer     <= 16'hFFFF;
            ctr_en   <= 1'b0;
            ctr_ien  <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            tip      <= 1'b0;
            al       <= 1'b0;
            iflag    <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            st       <= S_IDLE;
            q        <= 3'd0;
            bitcnt   <= 4'd0;
            shreg    <= 8'h00;
            pcnt     <= 16'd0;
            held     <= 1'b0;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
        end else begin
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            scl_o    <= scl_n;
            sda_o    <= sda_n;
            ack_o    <= acc;

            if (bus_start)
                busy <= 1'b1;
            else if (bus_stop)
                busy <= 1'b0;

            if (st != S_IDLE) begin
                if (qdone)
                    pcnt <= 16'd0;
                else if (cond_ok)
                    pcnt <= pcnt + 16'd1;
            end else begin
                pcnt <= 16'd0;
            end

            if (lost_now) begin
                st   <= S_IDLE;
                held <= 1'b0;
                tip  <= 1'b0;
                al   <= 1'b1;
                iflag <= 1'b1;
            end else begin
                case (st)
                    S_START: begin
                        if (qdone) begin
                            if (q == 3'd4) begin
                                st     <= S_BIT;
                                q      <= 3'd0;
                                bitcnt <= 4'd0;
                            end else begin
                                q <= q + 3'd1;
                            end
                        end
                    end
                    S_BIT: begin
                        if (qdone) begin
                            case (q)
                                3'd2: begin
                                    q <= 3'd3;
                                    if (cmd_rd && (bitcnt < 4'd8))
                                        shreg <= {shreg[6:0], sda_i};
                                    if (!cmd_rd && (bitcnt == 4'd8))
                                        rxack <= sda_i;
                                end
                                3'd3: begin
                                    q <= 3'd0;
                                    if (bitcnt == 4'd8) begin
                                        if (cmd_rd)
                                            rxr <= shreg;
                                        if (cmd_sto) begin
                                            st <= S_STOP;
                                        end else begin
                                            st    <= S_IDLE;
                                            held  <= 1'b1;
                                            tip   <= 1'b0;
                                            iflag <= 1'b1;
                                        end
                                    end else begin
                                        bitcnt <= bitcnt + 4'd1;
                                        if (!cmd_rd)
                                            shreg <= {shreg[6:0], 1'b0};
                                    end
                                end
                                default: q <= q + 3'd1;
                            endcase
                        end
                    end
                    S_STOP: begin
                        if (qdone) begin
                            if (q == 3'd3) begin
                                st    <= S_IDLE;
                                held  <= 1'b0;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                            end else begin
                                q <= q + 3'd1;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            // Register bus access (takes effect exactly once)
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            ctr_en  <= dat_i[7];
                            ctr_ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0])
                                iflag <= 1'b0;
                            if (ctr_en && (dat_i[5] | dat_i[4] | dat_i[6])) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                tip     <= dat_i[5] | dat_i[4];
                                if (dat_i[7])
                                    al <= 1'b0;
                                shreg <= txr;
                                pcnt  <= 16'd0;
                                if (dat_i[7]) begin
                                    st <= S_START;
                                    q  <= held ? 3'd0 : 3'd1;
                                end else if (dat_i[5] | dat_i[4]) begin
                                    st     <= S_BIT;
                                    q      <= 3'd0;
                                    bitcnt <= 4'd0;
                                end else begin
                                    st <= S_STOP;
                                    q  <= 3'd0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
                case (adr_i)
                    3'd0: dat_o <= prer[7:0];
                    3'd1: dat_o <= prer[15:8];
                    3'd2: dat_o <= {ctr_en, ctr_ien, 6'b000000};
                    3'd3: dat_o <= rxr;
                    3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
                    default: dat_o <= 8'h00;
                endcase
            end
        end
    end

endmodule
