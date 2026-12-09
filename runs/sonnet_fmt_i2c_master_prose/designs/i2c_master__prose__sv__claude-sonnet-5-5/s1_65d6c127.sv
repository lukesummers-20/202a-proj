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
        IDLE, SDAREL, SCLREL, STARTH, LOW0, LOW1, HIGH0, HIGH1,
        STOPA, STOPB, STOPC, STOPD
    } state_t;

    state_t state;

    logic [15:0] prer, cnt;
    logic [7:0]  ctr, txr, rxr, rxsh;
    logic        rxack, busy, al, tip, if_r;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic [3:0]  bitcnt;
    logic        arb_chk;
    logic        sda_prev, scl_prev;
    logic        acc;
    logic        start_det, stop_det;
    logic        cnt_z;
    logic        bitv, arb_set;
    logic [7:0]  sr;
    logic [7:0]  rdata;
    logic        al_now;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign start_det = scl_i & scl_prev & sda_prev & ~sda_i;
    assign stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;
    assign cnt_z     = (cnt == 16'd0);
    assign inta_o    = if_r & ctr[6];

    assign sr = {rxack, busy, al, 3'b000, tip, if_r};

    always_comb begin
        if (cmd_wr)
            bitv = (bitcnt < 4'd8) ? txr[~bitcnt[2:0]] : 1'b1;
        else
            bitv = (bitcnt < 4'd8) ? 1'b1 : cmd_ack;
        arb_set = bitv && ((cmd_wr && (bitcnt < 4'd8)) || (cmd_rd && (bitcnt == 4'd8)));
    end

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = ctr;
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr;
            default: rdata = 8'h00;
        endcase
    end

    always_comb begin
        al_now = (state != IDLE) &&
                 ( (arb_chk && ((state == HIGH0) || (state == HIGH1)) && scl_i && !sda_i) ||
                   (stop_det && (state != STOPC) && (state != STOPD)) );
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            prer     <= 16'hFFFF;
            cnt      <= 16'd0;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            rxsh     <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            if_r     <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            bitcnt   <= 4'd0;
            arb_chk  <= 1'b0;
            sda_prev <= 1'b1;
            scl_prev <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
        end else begin
            sda_prev <= sda_i;
            scl_prev <= scl_i;
            ack_o    <= acc;
            busy     <= (busy | start_det) & ~stop_det;

            // register access
            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= {dat_i[7:6], 6'b000000};
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (!(|dat_i[6:4]) || ctr[7]) begin
                                if (dat_i[0]) if_r <= 1'b0;
                                if ((|dat_i[6:4]) && (state == IDLE)) begin
                                    cmd_sto <= dat_i[6];
                                    cmd_rd  <= dat_i[5];
                                    cmd_wr  <= dat_i[4];
                                    cmd_ack <= dat_i[3];
                                    bitcnt  <= 4'd0;
                                    cnt     <= prer;
                                    arb_chk <= 1'b0;
                                    tip     <= dat_i[5] | dat_i[4];
                                    if (dat_i[7]) begin
                                        al    <= 1'b0;
                                        sda_o <= 1'b1;
                                        state <= SDAREL;
                                    end else if (dat_i[5] | dat_i[4]) begin
                                        scl_o <= 1'b0;
                                        state <= LOW0;
                                    end else begin
                                        scl_o <= 1'b0;
                                        state <= STOPA;
                                    end
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // protocol state machine
            case (state)
                SDAREL: begin
                    if (cnt_z) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= SCLREL;
                    end else cnt <= cnt - 16'd1;
                end
                SCLREL: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_z) begin
                        sda_o <= 1'b0;
                        cnt   <= prer;
                        state <= STARTH;
                    end else cnt <= cnt - 16'd1;
                end
                STARTH: begin
                    if (cnt_z) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        state <= LOW0;
                    end else cnt <= cnt - 16'd1;
                end
                LOW0: begin
                    if (cnt_z) begin
                        sda_o   <= bitv;
                        arb_chk <= arb_set;
                        cnt     <= prer;
                        state   <= LOW1;
                    end else cnt <= cnt - 16'd1;
                end
                LOW1: begin
                    if (cnt_z) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= HIGH0;
                    end else cnt <= cnt - 16'd1;
                end
                HIGH0: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_z) begin
                        cnt   <= prer;
                        state <= HIGH1;
                    end else cnt <= cnt - 16'd1;
                end
                HIGH1: begin
                    if (cnt_z) begin
                        if (cmd_rd && (bitcnt < 4'd8)) rxsh <= {rxsh[6:0], sda_i};
                        if (cmd_wr && (bitcnt == 4'd8)) rxack <= sda_i;
                        scl_o   <= 1'b0;
                        arb_chk <= 1'b0;
                        cnt     <= prer;
                        if (bitcnt == 4'd8) begin
                            if (cmd_rd) rxr <= rxsh;
                            if (cmd_sto) state <= STOPA;
                            else begin
                                state <= IDLE;
                                if_r  <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= LOW0;
                        end
                    end else cnt <= cnt - 16'd1;
                end
                STOPA: begin
                    if (cnt_z) begin
                        sda_o <= 1'b0;
                        cnt   <= prer;
                        state <= STOPB;
                    end else cnt <= cnt - 16'd1;
                end
                STOPB: begin
                    if (cnt_z) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= STOPC;
                    end else cnt <= cnt - 16'd1;
                end
                STOPC: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_z) begin
                        sda_o <= 1'b1;
                        cnt   <= prer;
                        state <= STOPD;
                    end else cnt <= cnt - 16'd1;
                end
                STOPD: begin
                    if (cnt_z) begin
                        state <= IDLE;
                        if_r  <= 1'b1;
                        tip   <= 1'b0;
                    end else cnt <= cnt - 16'd1;
                end
                default: ;
            endcase

            // arbitration loss
            if (al_now) begin
                scl_o   <= 1'b1;
                sda_o   <= 1'b1;
                state   <= IDLE;
                tip     <= 1'b0;
                al      <= 1'b1;
                if_r    <= 1'b1;
                arb_chk <= 1'b0;
            end
        end
    end

endmodule
