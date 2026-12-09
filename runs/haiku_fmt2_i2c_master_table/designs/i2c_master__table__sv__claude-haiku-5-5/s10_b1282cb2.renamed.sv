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

    typedef enum logic [2:0] {
        S_IDLE  = 3'd0,
        S_START = 3'd1,
        S_WR    = 3'd2,
        S_RD    = 3'd3,
        S_ACK   = 3'd4,
        S_STOP  = 3'd5,
        S_DONE  = 3'd6
    } state_t;

    state_t      st;
    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, if_flag_q;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [1:0]  ph;
    logic [15:0] cnt;
    logic [2:0]  bitcnt;
    logic        scl_idle, sda_idle, prev_sda, ack_r;
    logic [7:0]  dat_r;

    logic        access;
    logic        samp;
    logic        start_seen, stop_seen;
    logic        al_cond;
    logic [7:0]  rdmux;

    assign access     = cyc_i & stb_i & ~ack_r;
    assign samp       = (cnt == prer);
    assign start_seen = scl_i & prev_sda & ~sda_i;
    assign stop_seen  = scl_i & ~prev_sda & sda_i;

    assign ack_o = ack_r;
    assign dat_o = dat_r;

    always_comb begin
        inta_o = if_flag_q & ien;
    end

    // read mux
    always_comb begin
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {en, ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b0, tip, if_flag_q};
            default: rdmux = 8'h00;
        endcase
    end

    // bus output drive (combinational from state registers)
    always_comb begin
        scl_o = scl_idle;
        sda_o = sda_idle;
        case (st)
            S_START: begin
                case (ph)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b1; end
                    2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b0; sda_o = 1'b0; end
                endcase
            end
            S_WR: begin
                scl_o = (ph == 2'd1) | (ph == 2'd2);
                sda_o = txr[bitcnt];
            end
            S_RD: begin
                scl_o = (ph == 2'd1) | (ph == 2'd2);
                sda_o = 1'b1;
            end
            S_ACK: begin
                scl_o = (ph == 2'd1) | (ph == 2'd2);
                sda_o = cmd_rd ? cmd_ack : 1'b1;
            end
            S_STOP: begin
                case (ph)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b1; sda_o = 1'b1; end
                endcase
            end
            default: ;
        endcase
    end

    // arbitration loss condition
    always_comb begin
        al_cond = 1'b0;
        if (st == S_START || st == S_WR || st == S_RD || st == S_ACK) begin
            if (stop_seen) al_cond = 1'b1;
        end
        if (samp && (ph == 2'd2)) begin
            if (st == S_WR && txr[bitcnt] && !sda_i) al_cond = 1'b1;
            if (st == S_ACK && cmd_rd && cmd_ack && !sda_i) al_cond = 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer      <= 16'hFFFF;
            en        <= 1'b0;
            ien       <= 1'b0;
            txr       <= 8'h00;
            rxr       <= 8'h00;
            rxack     <= 1'b0;
            busy      <= 1'b0;
            al        <= 1'b0;
            tip       <= 1'b0;
            if_flag_q       <= 1'b0;
            cmd_sta   <= 1'b0;
            cmd_sto   <= 1'b0;
            cmd_rd    <= 1'b0;
            cmd_wr    <= 1'b0;
            cmd_ack   <= 1'b0;
            st        <= S_IDLE;
            ph        <= 2'd0;
            cnt       <= 16'd0;
            bitcnt    <= 3'd7;
            scl_idle  <= 1'b1;
            sda_idle  <= 1'b1;
            prev_sda  <= 1'b1;
            ack_r     <= 1'b0;
            dat_r     <= 8'h00;
        end else begin
            prev_sda <= sda_i;
            scl_idle <= scl_o;
            sda_idle <= sda_o;
            ack_r    <= access;

            if (start_seen)
                busy <= 1'b1;
            else if (stop_seen)
                busy <= 1'b0;

            // register bus access
            if (access) begin
                dat_r <= rdmux;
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
                            if (dat_i[0]) if_flag_q <= 1'b0;
                            if (dat_i[7]) al  <= 1'b0;
                            if (en && (st == S_IDLE) && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                tip     <= 1'b1;
                                ph      <= 2'd0;
                                cnt     <= 16'd0;
                                bitcnt  <= 3'd7;
                                if (dat_i[7])
                                    st <= S_START;
                                else if (dat_i[4])
                                    st <= S_WR;
                                else if (dat_i[5])
                                    st <= S_RD;
                                else
                                    st <= S_STOP;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // command sequencer
            case (st)
                S_START, S_WR, S_RD, S_ACK, S_STOP: begin
                    if (al_cond) begin
                        st       <= S_IDLE;
                        al       <= 1'b1;
                        if_flag_q      <= 1'b1;
                        tip      <= 1'b0;
                        scl_idle <= 1'b1;
                        sda_idle <= 1'b1;
                        ph       <= 2'd0;
                        cnt      <= 16'd0;
                    end else if (samp) begin
                        cnt <= 16'd0;
                        ph  <= ph + 2'd1;
                        case (st)
                            S_START: begin
                                if (ph == 2'd3) begin
                                    if (cmd_wr) begin
                                        st     <= S_WR;
                                        bitcnt <= 3'd7;
                                    end else if (cmd_rd) begin
                                        st     <= S_RD;
                                        bitcnt <= 3'd7;
                                    end else if (cmd_sto) begin
                                        st <= S_STOP;
                                    end else begin
                                        st <= S_DONE;
                                    end
                                end
                            end
                            S_WR: begin
                                if (ph == 2'd3) begin
                                    if (bitcnt == 3'd0)
                                        st <= S_ACK;
                                    else
                                        bitcnt <= bitcnt - 3'd1;
                                end
                            end
                            S_RD: begin
                                if (ph == 2'd2)
                                    rxr <= {rxr[6:0], sda_i};
                                if (ph == 2'd3) begin
                                    if (bitcnt == 3'd0)
                                        st <= S_ACK;
                                    else
                                        bitcnt <= bitcnt - 3'd1;
                                end
                            end
                            S_ACK: begin
                                if (ph == 2'd2 && !cmd_rd)
                                    rxack <= sda_i;
                                if (ph == 2'd3) begin
                                    if (cmd_sto)
                                        st <= S_STOP;
                                    else
                                        st <= S_DONE;
                                end
                            end
                            S_STOP: begin
                                if (ph == 2'd2) begin
                                    st <= S_DONE;
                                    ph <= 2'd0;
                                end
                            end
                            default: ;
                        endcase
                    end else if (ph != 2'd1 || scl_i) begin
                        cnt <= cnt + 16'd1;
                    end
                end
                S_DONE: begin
                    st  <= S_IDLE;
                    if_flag_q <= 1'b1;
                    tip <= 1'b0;
                    ph  <= 2'd0;
                    cnt <= 16'd0;
                end
                default: ;
            endcase
        end
    end

endmodule
