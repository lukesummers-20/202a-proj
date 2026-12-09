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
        S_IDLE,
        S_RS0,   // repeated start: scl low, sda released
        S_RS1,   // scl released, sda released
        S_SS1,   // start: scl high, sda low
        S_SS0,   // scl low, sda low
        S_B0,    // bit phase 0: scl low, data set
        S_B1,    // bit phase 1: scl released
        S_B2,    // bit phase 2: scl high, sample
        S_B3,    // bit phase 3: scl low
        S_ST0,   // stop: scl low, sda low
        S_ST1,   // stop: scl high, sda low
        S_ST2    // stop: scl high, sda released
    } state_t;

    state_t state;

    // registers
    logic [15:0] prer;
    logic        en_r;
    logic        ien_r;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  shreg;
    logic        rxack;
    logic        busy;
    logic        al;
    logic        tip;
    logic        iflag;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        held;
    logic [3:0]  bit_idx;
    logic [15:0] tmr;
    logic        scl_q, sda_q;

    // combinational helpers
    logic acc;
    logic cr_wr;
    logic cmd_go;
    logic [7:0] rd_val;
    logic scl_n, sda_n;
    logic dbit;
    logic chk;
    logic en_cnt;
    logic done;
    logic bus_start, bus_stop;
    logic stop_gen;
    logic al_bit, al_stop, al_now;

    assign acc     = cyc_i & stb_i & ~ack_o;
    assign cr_wr   = acc & we_i & (adr_i == 3'd4);
    assign cmd_go  = cr_wr & en_r & (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4]);

    assign scl_o = scl_n;
    assign sda_o = sda_n;

    assign inta_o = iflag & ien_r;

    assign bus_start = sda_q & ~sda_i & scl_q & scl_i;
    assign bus_stop  = ~sda_q & sda_i & scl_q & scl_i;

    assign stop_gen = (state == S_ST0) || (state == S_ST1) || (state == S_ST2);

    // data bit driven on sda in bit phases
    always_comb begin
        if (c_wr && (bit_idx != 4'd8))
            dbit = txr[~bit_idx[2:0]];
        else if (c_rd && (bit_idx == 4'd8))
            dbit = c_ack;
        else
            dbit = 1'b1;
    end

    // a 1 is being driven and must be checked against the bus
    assign chk = (c_wr && (bit_idx != 4'd8) && txr[~bit_idx[2:0]]) ||
                 (c_rd && (bit_idx == 4'd8) && c_ack);

    // phase timing: count only while scl is low or scl_i is high
    assign en_cnt = ~scl_n | scl_i;
    assign done   = en_cnt & (tmr == 16'd0);

    assign al_bit  = (state == S_B2) & done & chk & ~sda_i;
    assign al_stop = tip & ~stop_gen & bus_stop;
    assign al_now  = al_bit | al_stop;

    // read multiplexer
    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en_r, ien_r, 6'b000000};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_val = 8'h00;
        endcase
    end

    // line levels per state
    always_comb begin
        scl_n = 1'b1;
        sda_n = 1'b1;
        case (state)
            S_IDLE: begin scl_n = ~held; sda_n = 1'b1; end
            S_RS0:  begin scl_n = 1'b0;  sda_n = 1'b1; end
            S_RS1:  begin scl_n = 1'b1;  sda_n = 1'b1; end
            S_SS1:  begin scl_n = 1'b1;  sda_n = 1'b0; end
            S_SS0:  begin scl_n = 1'b0;  sda_n = 1'b0; end
            S_B0:   begin scl_n = 1'b0;  sda_n = dbit; end
            S_B1:   begin scl_n = 1'b1;  sda_n = dbit; end
            S_B2:   begin scl_n = 1'b1;  sda_n = dbit; end
            S_B3:   begin scl_n = 1'b0;  sda_n = dbit; end
            S_ST0:  begin scl_n = 1'b0;  sda_n = 1'b0; end
            S_ST1:  begin scl_n = 1'b1;  sda_n = 1'b0; end
            S_ST2:  begin scl_n = 1'b1;  sda_n = 1'b1; end
            default: begin scl_n = 1'b1; sda_n = 1'b1; end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            en_r    <= 1'b0;
            ien_r   <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            iflag   <= 1'b0;
            c_sta   <= 1'b0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            held    <= 1'b0;
            bit_idx <= 4'd0;
            tmr     <= 16'd0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            state   <= S_IDLE;
        end else begin
            scl_q <= scl_i;
            sda_q <= sda_i;
            ack_o <= acc;

            // register bus
            if (acc) begin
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
                        default: ;
                    endcase
                end
            end

            // IACK
            if (cr_wr && dat_i[0])
                iflag <= 1'b0;

            // bus busy tracking
            if (bus_start)
                busy <= 1'b1;
            else if (bus_stop)
                busy <= 1'b0;

            // core FSM
            if (al_now) begin
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
                held  <= 1'b0;
                state <= S_IDLE;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (cmd_go) begin
                            c_sta   <= dat_i[7];
                            c_sto   <= dat_i[6];
                            c_rd    <= dat_i[5];
                            c_wr    <= dat_i[4];
                            c_ack   <= dat_i[3];
                            tip     <= dat_i[5] | dat_i[4];
                            if (dat_i[7])
                                al <= 1'b0;
                            bit_idx <= 4'd0;
                            tmr     <= prer;
                            if (dat_i[7])
                                state <= held ? S_RS0 : S_RS1;
                            else if (dat_i[5] | dat_i[4])
                                state <= S_B0;
                            else
                                state <= S_ST0;
                        end
                    end
                    default: begin
                        if (done) begin
                            tmr <= prer;
                            case (state)
                                S_RS0: state <= S_RS1;
                                S_RS1: state <= S_SS1;
                                S_SS1: begin
                                    held  <= 1'b1;
                                    state <= S_SS0;
                                end
                                S_SS0: state <= S_B0;
                                S_B0:  state <= S_B1;
                                S_B1:  state <= S_B2;
                                S_B2: begin
                                    state <= S_B3;
                                    if (c_rd && (bit_idx != 4'd8))
                                        shreg <= {shreg[6:0], sda_i};
                                    if (c_wr && (bit_idx == 4'd8))
                                        rxack <= sda_i;
                                end
                                S_B3: begin
                                    if (bit_idx != 4'd8) begin
                                        bit_idx <= bit_idx + 4'd1;
                                        state   <= S_B0;
                                    end else if (c_sto) begin
                                        state <= S_ST0;
                                    end else begin
                                        state <= S_IDLE;
                                        iflag <= 1'b1;
                                        tip   <= 1'b0;
                                        held  <= 1'b1;
                                        if (c_rd)
                                            rxr <= shreg;
                                    end
                                end
                                S_ST0: state <= S_ST1;
                                S_ST1: state <= S_ST2;
                                S_ST2: begin
                                    state <= S_IDLE;
                                    iflag <= 1'b1;
                                    tip   <= 1'b0;
                                    held  <= 1'b0;
                                    if (c_rd)
                                        rxr <= shreg;
                                end
                                default: state <= S_IDLE;
                            endcase
                        end else if (en_cnt) begin
                            tmr <= tmr - 16'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
