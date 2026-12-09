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
        IDLE, HLD, RS0, S0, ST1, ST2, Q0, Q1, Q2, Q3, SP0, SP1, SP2, FIN
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sr;
    logic [16:0] cnt;
    logic [3:0]  bc;
    logic        cmd_sta, cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        hold, tip, ifl, al, rxack, busy;
    logic        scl_r, sda_r;
    logic        sda_prev, scl_prev;

    assign scl_o  = scl_r;
    assign sda_o  = sda_r;
    assign inta_o = ifl & ien;

    logic start_det, stop_det;
    assign start_det = scl_i & scl_prev & sda_prev & ~sda_i;
    assign stop_det  = scl_i & scl_prev & ~sda_prev & sda_i;

    logic [16:0] ldv;
    assign ldv = {1'b0, prer} + 17'd1;

    logic tick;
    assign tick = (cnt == 17'd0);

    logic access;
    assign access = cyc_i & stb_i & ~ack_o;

    logic [7:0] rdmux;
    always_comb begin
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {en, ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdmux = 8'h00;
        endcase
    end

    function automatic logic nxt_sda(input logic wr, input logic [3:0] b,
                                     input logic s7, input logic ack);
        if (wr) nxt_sda = (b < 4'd8) ? s7 : 1'b1;
        else    nxt_sda = (b == 4'd8) ? ack : 1'b1;
    endfunction

    logic al_bit, al_stop;
    always_comb begin
        al_bit = ((state == Q2) || (state == Q3)) && scl_i && sda_r && !sda_i &&
                 ((cmd_wr && (bc < 4'd8)) || (cmd_rd && (bc == 4'd8) && cmd_ack));
        al_stop = stop_det && ((state == ST1) || (state == ST2) || (state == Q0) ||
                               (state == Q1) || (state == Q2) || (state == Q3));
    end

    logic cmd_accept;
    assign cmd_accept = en & (dat_i[6] | dat_i[5] | dat_i[4]);

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= IDLE;
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            sr       <= 8'h00;
            cnt      <= 17'd0;
            bc       <= 4'd0;
            cmd_sta  <= 1'b0;
            cmd_sto  <= 1'b0;
            cmd_rd   <= 1'b0;
            cmd_wr   <= 1'b0;
            cmd_ack  <= 1'b0;
            hold     <= 1'b0;
            tip      <= 1'b0;
            ifl      <= 1'b0;
            al       <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            scl_r    <= 1'b1;
            sda_r    <= 1'b1;
            sda_prev <= 1'b1;
            scl_prev <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
        end else begin
            sda_prev <= sda_i;
            scl_prev <= scl_i;
            ack_o    <= access;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (access) begin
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
                            if (dat_i[0]) ifl <= 1'b0;
                            if (cmd_accept && (state == IDLE)) begin
                                cmd_sta <= dat_i[7];
                                cmd_sto <= dat_i[6];
                                cmd_rd  <= dat_i[5];
                                cmd_wr  <= dat_i[4];
                                cmd_ack <= dat_i[3];
                                if (dat_i[7]) al <= 1'b0;
                                tip <= dat_i[5] | dat_i[4];
                                sr  <= txr;
                                cnt <= ldv;
                                bc  <= 4'd0;
                                if (hold)
                                    state <= HLD;
                                else if (dat_i[5] | dat_i[4] | dat_i[7])
                                    state <= S0;
                                else
                                    state <= FIN;
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    dat_o <= rdmux;
                end
            end

            // core state machine
            case (state)
                IDLE: ;

                HLD: begin
                    if (tick) begin
                        cnt <= ldv;
                        if (cmd_sta) begin
                            sda_r <= 1'b1;
                            state <= RS0;
                        end else if (cmd_rd | cmd_wr) begin
                            sda_r <= nxt_sda(cmd_wr, bc, sr[7], cmd_ack);
                            state <= Q1;
                        end else begin
                            sda_r <= 1'b0;
                            state <= SP0;
                        end
                    end else cnt <= cnt - 17'd1;
                end

                RS0: begin
                    if (tick) begin
                        scl_r <= 1'b1;
                        cnt   <= ldv;
                        state <= S0;
                    end else cnt <= cnt - 17'd1;
                end

                S0: begin
                    if (scl_i && sda_i) begin
                        if (tick) begin
                            sda_r <= 1'b0;
                            cnt   <= ldv;
                            state <= ST1;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ldv;
                end

                ST1: begin
                    if (tick) begin
                        scl_r <= 1'b0;
                        hold  <= 1'b1;
                        cnt   <= ldv;
                        state <= ST2;
                    end else cnt <= cnt - 17'd1;
                end

                ST2: begin
                    if (tick) begin
                        sda_r <= nxt_sda(cmd_wr, bc, sr[7], cmd_ack);
                        cnt   <= ldv;
                        state <= Q1;
                    end else cnt <= cnt - 17'd1;
                end

                Q0: begin
                    if (tick) begin
                        sda_r <= nxt_sda(cmd_wr, bc, sr[7], cmd_ack);
                        cnt   <= ldv;
                        state <= Q1;
                    end else cnt <= cnt - 17'd1;
                end

                Q1: begin
                    if (tick) begin
                        scl_r <= 1'b1;
                        cnt   <= ldv;
                        state <= Q2;
                    end else cnt <= cnt - 17'd1;
                end

                Q2: begin
                    if (scl_i) begin
                        if (tick) begin
                            cnt   <= ldv;
                            state <= Q3;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ldv;
                end

                Q3: begin
                    if (scl_i) begin
                        if (tick) begin
                            scl_r <= 1'b0;
                            if (bc < 4'd8) begin
                                bc    <= bc + 4'd1;
                                cnt   <= ldv;
                                state <= Q0;
                                if (cmd_wr) sr <= {sr[6:0], 1'b0};
                                else        sr <= {sr[6:0], sda_i};
                            end else begin
                                if (cmd_wr)      rxack <= sda_i;
                                else if (cmd_rd) rxr   <= sr;
                                if (cmd_sto) begin
                                    cmd_sta <= 1'b0;
                                    cmd_rd  <= 1'b0;
                                    cmd_wr  <= 1'b0;
                                    cnt     <= ldv;
                                    state   <= HLD;
                                end else begin
                                    tip   <= 1'b0;
                                    ifl   <= 1'b1;
                                    state <= IDLE;
                                end
                            end
                        end else cnt <= cnt - 17'd1;
                    end
                end

                SP0: begin
                    if (tick) begin
                        scl_r <= 1'b1;
                        cnt   <= ldv;
                        state <= SP1;
                    end else cnt <= cnt - 17'd1;
                end

                SP1: begin
                    if (scl_i) begin
                        if (tick) begin
                            sda_r <= 1'b1;
                            cnt   <= ldv;
                            state <= SP2;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= ldv;
                end

                SP2: begin
                    if (tick) begin
                        hold  <= 1'b0;
                        tip   <= 1'b0;
                        ifl   <= 1'b1;
                        state <= IDLE;
                    end else cnt <= cnt - 17'd1;
                end

                FIN: begin
                    tip   <= 1'b0;
                    ifl   <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase

            // arbitration lost (overrides everything)
            if (al_bit || al_stop) begin
                state <= IDLE;
                scl_r <= 1'b1;
                sda_r <= 1'b1;
                hold  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
