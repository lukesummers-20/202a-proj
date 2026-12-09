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
        IDLE, ST_A, ST_B, ST_B2, ST_C,
        L1, L2, H0, H1, H2,
        SP_A, SP_B, SP_C, SP_D
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        ctr_en, ctr_ien;
    logic [7:0]  txr, rxr, sh;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        if_r, tip, al, busy, rxack;
    logic        scl_d, sda_d;

    logic        do_acc;
    logic        go;
    logic        start_c, stop_c;
    logic        intent, al_case1, al_case2, al_ev;
    logic        nxt_sda;
    logic [7:0]  sr, rdata;

    assign do_acc = cyc_i & stb_i & ~ack_o;
    assign go     = do_acc & we_i & (adr_i == 3'd4) & ctr_en & (|dat_i[6:4]) & (state == IDLE);

    assign start_c = scl_i & scl_d &  sda_d & ~sda_i;
    assign stop_c  = scl_i & scl_d & ~sda_d &  sda_i;

    assign intent   = (bitcnt < 4'd8) ? c_wr : c_rd;
    assign al_case1 = ((state == H1) || (state == H2)) && scl_i && sda_o && !sda_i && intent;
    assign al_case2 = stop_c && (state != IDLE) && (state != SP_C) && (state != SP_D);
    assign al_ev    = al_case1 | al_case2;

    assign nxt_sda = (bitcnt < 4'd8) ? (c_wr ? sh[7] : 1'b1)
                                     : (c_wr ? 1'b1 : c_ack);

    assign sr = {rxack, busy, al, 3'b000, tip, if_r};

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {ctr_en, ctr_ien, 6'b000000};
            3'd3:    rdata = rxr;
            3'd4:    rdata = sr;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            prer    <= 16'hFFFF;
            ctr_en  <= 1'b0;
            ctr_ien <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sh      <= 8'h00;
            cnt     <= 16'h0000;
            bitcnt  <= 4'd0;
            c_sta   <= 1'b0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            if_r    <= 1'b0;
            tip     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            inta_o  <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            ack_o  <= cyc_i & stb_i & ~ack_o;
            scl_d  <= scl_i;
            sda_d  <= sda_i;
            inta_o <= if_r & ctr_ien;

            if (start_c)     busy <= 1'b1;
            else if (stop_c) busy <= 1'b0;

            // register bus
            if (do_acc) begin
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
                            if (dat_i[0]) if_r <= 1'b0;
                            if (go) begin
                                c_sta <= dat_i[7];
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                if (dat_i[7]) al <= 1'b0;
                                tip <= dat_i[5] | dat_i[4];
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    dat_o <= rdata;
                end
            end

            // engine
            case (state)
                IDLE: begin
                    if (go) begin
                        cnt    <= prer;
                        bitcnt <= 4'd0;
                        sh     <= txr;
                        if (dat_i[7]) begin
                            sda_o <= 1'b1;
                            state <= ST_A;
                        end else if (dat_i[5] | dat_i[4]) begin
                            scl_o <= 1'b0;
                            state <= L1;
                        end else begin
                            scl_o <= 1'b0;
                            state <= SP_A;
                        end
                    end
                end

                ST_A: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= ST_B;
                    end else cnt <= cnt - 16'd1;
                end

                ST_B: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= ST_B2;
                    end
                end

                ST_B2: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b0;
                        cnt   <= prer;
                        state <= ST_C;
                    end else cnt <= cnt - 16'd1;
                end

                ST_C: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        if (c_rd | c_wr) state <= L1;
                        else if (c_sto)  state <= SP_A;
                        else begin
                            if_r  <= 1'b1;
                            tip   <= 1'b0;
                            state <= IDLE;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                L1: begin
                    if (cnt == 16'd0) begin
                        sda_o <= nxt_sda;
                        cnt   <= prer;
                        state <= L2;
                    end else cnt <= cnt - 16'd1;
                end

                L2: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= H0;
                    end else cnt <= cnt - 16'd1;
                end

                H0: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= H1;
                    end
                end

                H1: begin
                    if (cnt == 16'd0) begin
                        if (bitcnt < 4'd8) sh <= {sh[6:0], sda_i};
                        else if (c_wr)     rxack <= sda_i;
                        cnt   <= prer;
                        state <= H2;
                    end else cnt <= cnt - 16'd1;
                end

                H2: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        if (bitcnt == 4'd8) begin
                            if (c_sto) state <= SP_A;
                            else begin
                                if_r  <= 1'b1;
                                tip   <= 1'b0;
                                state <= IDLE;
                                if (c_rd) rxr <= sh;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= L1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                SP_A: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b0;
                        cnt   <= prer;
                        state <= SP_B;
                    end else cnt <= cnt - 16'd1;
                end

                SP_B: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        state <= SP_C;
                    end else cnt <= cnt - 16'd1;
                end

                SP_C: begin
                    if (scl_i) begin
                        cnt   <= prer;
                        state <= SP_D;
                    end
                end

                SP_D: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b1;
                        if_r  <= 1'b1;
                        tip   <= 1'b0;
                        state <= IDLE;
                        if (c_rd) rxr <= sh;
                    end else cnt <= cnt - 16'd1;
                end

                default: state <= IDLE;
            endcase

            // arbitration lost
            if (al_ev) begin
                state <= IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
            end
        end
    end

endmodule
