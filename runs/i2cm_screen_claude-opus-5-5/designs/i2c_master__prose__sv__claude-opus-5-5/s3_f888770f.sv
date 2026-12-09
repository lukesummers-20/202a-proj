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
        S_IDLE, S_HOLD,
        S_ST0, S_ST1, S_ST2, S_ST3,
        S_BL0, S_BL1, S_BH1, S_BH2, S_BL2,
        S_SP0, S_SP1, S_SP2
    } state_t;

    typedef struct packed {
        logic sta;
        logic sto;
        logic rd;
        logic wr;
        logic ack;
    } cmd_t;

    // registers
    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic        rxack, busy, al, tip, irq;

    logic        en, ien;
    assign en  = ctr[7];
    assign ien = ctr[6];

    // core state
    state_t      state;
    cmd_t        cmd;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic [7:0]  sr;

    // bus condition detection
    logic scl_d, sda_d;
    logic start_det, stop_det;

    logic wr_acc, rd_acc;
    logic cmd_go;
    logic al_bit, al_stop, al_event;
    logic done_c;
    logic bitval;
    logic [7:0] rd_mux;

    always_comb begin
        wr_acc = cyc_i & stb_i & we_i & ~ack_o;
        rd_acc = cyc_i & stb_i & ~we_i & ~ack_o;

        cmd_go = wr_acc && (adr_i == 3'd4) && en &&
                 (dat_i[6] | dat_i[5] | dat_i[4]) &&
                 ((state == S_IDLE) || (state == S_HOLD));

        start_det = scl_d && scl_i && sda_d && !sda_i;
        stop_det  = scl_d && scl_i && !sda_d && sda_i;

        al_bit = ((state == S_BH1) || (state == S_BH2)) && sda_o && scl_i && !sda_i &&
                 ((cmd.wr && (bitcnt != 4'd8)) || (cmd.rd && (bitcnt == 4'd8)));
        al_stop = stop_det && !((state == S_IDLE) || (state == S_HOLD) ||
                                (state == S_SP1)  || (state == S_SP2));
        al_event = en && (al_bit || al_stop);

        done_c = en && !al_event &&
                 (((state == S_BL2) && (cnt == 16'd0) && (bitcnt == 4'd8) && !cmd.sto) ||
                  ((state == S_SP2) && (cnt == 16'd0)));

        if (bitcnt == 4'd8) bitval = cmd.wr ? 1'b1 : cmd.ack;
        else                bitval = cmd.wr ? sr[7] : 1'b1;

        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = ctr;
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = {rxack, busy, al, 3'b000, tip, irq};
            default: rd_mux = 8'h00;
        endcase
    end

    // host bus interface, registers, status
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            irq    <= 1'b0;
            scl_d  <= 1'b1;
            sda_d  <= 1'b1;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;
            if (rd_acc) dat_o <= rd_mux;

            scl_d <= scl_i;
            sda_d <= sda_i;
            busy  <= (busy | start_det) & ~stop_det;

            inta_o <= ien & irq;

            if (wr_acc) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= {dat_i[7:6], 6'b0};
                    3'd3: txr        <= dat_i;
                    default: ;
                endcase
            end

            // IF
            if (done_c || al_event)
                irq <= 1'b1;
            else if (wr_acc && (adr_i == 3'd4) && dat_i[0])
                irq <= 1'b0;

            // TIP
            if (cmd_go)
                tip <= dat_i[5] | dat_i[4];
            else if (done_c || al_event || !en)
                tip <= 1'b0;

            // AL
            if (al_event)
                al <= 1'b1;
            else if (cmd_go && dat_i[7])
                al <= 1'b0;

            // RxACK
            if (en && !al_event && (state == S_BH2) && (cnt == 16'd0) && (bitcnt == 4'd8))
                rxack <= sda_i;
        end
    end

    // I2C core FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            cmd    <= '0;
            cnt    <= 16'd0;
            bitcnt <= 4'd0;
            sr     <= 8'h00;
            rxr    <= 8'h00;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
        end else if (!en) begin
            state <= S_IDLE;
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end else if (al_event) begin
            state <= S_IDLE;
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_IDLE, S_HOLD: begin
                    if (cmd_go) begin
                        cmd.sta <= dat_i[7];
                        cmd.sto <= dat_i[6];
                        cmd.rd  <= dat_i[5];
                        cmd.wr  <= dat_i[4];
                        cmd.ack <= dat_i[3];
                        bitcnt  <= 4'd0;
                        sr      <= txr;
                        cnt     <= prer;
                        if (dat_i[7] && (dat_i[5] | dat_i[4])) begin
                            state <= S_ST0;
                            sda_o <= 1'b1;
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= S_BL0;
                        end else begin
                            state <= S_SP0;
                            scl_o <= 1'b0;
                            sda_o <= 1'b0;
                        end
                    end
                end

                S_ST0: begin
                    if (cnt == 16'd0) begin
                        state <= S_ST1;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                S_ST1: begin
                    if (cnt == 16'd0) begin
                        state <= S_ST2;
                        sda_o <= 1'b0;
                        cnt   <= prer;
                    end else if (scl_i) cnt <= cnt - 16'd1;
                end

                S_ST2: begin
                    if (cnt == 16'd0) begin
                        state <= S_ST3;
                        scl_o <= 1'b0;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                S_ST3: begin
                    if (cnt == 16'd0) begin
                        state <= S_BL0;
                    end else cnt <= cnt - 16'd1;
                end

                S_BL0: begin
                    scl_o <= 1'b0;
                    sda_o <= bitval;
                    cnt   <= prer;
                    state <= S_BL1;
                end

                S_BL1: begin
                    if (cnt == 16'd0) begin
                        state <= S_BH1;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                S_BH1: begin
                    if (cnt == 16'd0) begin
                        state <= S_BH2;
                        cnt   <= prer;
                    end else if (scl_i) cnt <= cnt - 16'd1;
                end

                S_BH2: begin
                    if (cnt == 16'd0) begin
                        if (bitcnt != 4'd8) sr <= {sr[6:0], sda_i};
                        scl_o <= 1'b0;
                        state <= S_BL2;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                S_BL2: begin
                    if (cnt == 16'd0) begin
                        if (bitcnt == 4'd8) begin
                            if (cmd.rd) rxr <= sr;
                            if (cmd.sto) begin
                                state <= S_SP0;
                                sda_o <= 1'b0;
                                scl_o <= 1'b0;
                                cnt   <= prer;
                            end else begin
                                state <= S_HOLD;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= S_BL0;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_SP0: begin
                    if (cnt == 16'd0) begin
                        state <= S_SP1;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end else cnt <= cnt - 16'd1;
                end

                S_SP1: begin
                    if (cnt == 16'd0) begin
                        state <= S_SP2;
                        sda_o <= 1'b1;
                        cnt   <= prer;
                    end else if (scl_i) cnt <= cnt - 16'd1;
                end

                S_SP2: begin
                    if (cnt == 16'd0) begin
                        state <= S_IDLE;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end else cnt <= cnt - 16'd1;
                end

                default: begin
                    state <= S_IDLE;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
