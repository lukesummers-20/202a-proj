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
        S_IDLE, S_ST_A, S_ST_B, S_ST_C, S_ST_D,
        S_BT_A, S_BT_B, S_BT_C, S_BT_D,
        S_SP_A, S_SP_B, S_SP_C
    } state_t;

    typedef struct packed {
        logic sto;
        logic rd;
        logic wr;
        logic ack;
    } cmd_t;

    state_t      state;
    cmd_t        cmd;
    logic [15:0] prer;
    logic [16:0] cnt;
    logic [7:0]  ctr, txr, rxr, txsr, rxsr;
    logic [3:0]  bitcnt;
    logic        own_stop;
    logic        tip, iflag, al, busy, rxack;
    logic        sScl, sSda, dScl, dSda;

    logic acc, wr_acc, rd_acc, cmd_wr, new_cmd;
    logic start_det, stop_det;
    logic is_b, done;
    logic is_wbit, bval;
    logic arb_fail, al_lost;
    logic [16:0] prer_p1, prer_ext;

    assign acc    = cyc_i & stb_i & ~ack_o;
    assign wr_acc = acc & we_i;
    assign rd_acc = acc & ~we_i;
    assign cmd_wr = wr_acc && (adr_i == 3'd4);
    assign new_cmd = cmd_wr && ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4]);

    assign start_det = dScl & sScl & dSda & ~sSda;
    assign stop_det  = dScl & sScl & ~dSda & sSda;

    assign prer_ext = {1'b0, prer};
    assign prer_p1  = prer_ext + 17'd1;

    always_comb begin
        is_b = (state == S_ST_B) || (state == S_BT_B) || (state == S_SP_B);
        done = (cnt == 17'd0) && (!is_b || sScl);
        if (!bitcnt[3]) begin
            is_wbit = cmd.wr;
            bval    = cmd.wr ? txsr[7] : 1'b1;
        end else begin
            is_wbit = ~cmd.wr;
            bval    = cmd.wr ? 1'b1 : cmd.ack;
        end
        arb_fail = ((state == S_BT_B) || (state == S_BT_C)) && is_wbit && bval
                   && sScl && !sSda;
        al_lost  = (state != S_IDLE) && (arb_fail || (stop_det && !own_stop));
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            cmd      <= '0;
            prer     <= 16'hFFFF;
            cnt      <= '0;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            txsr     <= 8'h00;
            rxsr     <= 8'h00;
            bitcnt   <= '0;
            own_stop <= 1'b0;
            tip      <= 1'b0;
            iflag    <= 1'b0;
            al       <= 1'b0;
            busy     <= 1'b0;
            rxack    <= 1'b0;
            sScl     <= 1'b1;
            sSda     <= 1'b1;
            dScl     <= 1'b1;
            dSda     <= 1'b1;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            inta_o   <= 1'b0;
        end else begin
            // bus interface
            ack_o <= acc;
            if (rd_acc) begin
                case (adr_i)
                    3'd0: dat_o <= prer[7:0];
                    3'd1: dat_o <= prer[15:8];
                    3'd2: dat_o <= ctr;
                    3'd3: dat_o <= rxr;
                    3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, iflag};
                    default: dat_o <= 8'h00;
                endcase
            end
            if (wr_acc) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= dat_i;
                    3'd3: txr        <= dat_i;
                    3'd4: if (dat_i[0]) iflag <= 1'b0;
                    default: ;
                endcase
            end

            inta_o <= iflag & ctr[6];

            // line sampling / bus state
            sScl <= scl_i;
            sSda <= sda_i;
            dScl <= sScl;
            dSda <= sSda;
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // phase counter default behaviour
            if (is_b && !sScl)       cnt <= prer_ext;
            else if (cnt != 17'd0)   cnt <= cnt - 17'd1;

            if (state == S_IDLE) begin
                if (!ctr[7]) begin
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
                if (new_cmd) begin
                    cmd.sto  <= dat_i[6];
                    cmd.rd   <= dat_i[5];
                    cmd.wr   <= dat_i[4];
                    cmd.ack  <= dat_i[3];
                    txsr     <= txr;
                    bitcnt   <= 4'd0;
                    own_stop <= 1'b0;
                    tip      <= dat_i[5] | dat_i[4];
                    if (dat_i[7]) al <= 1'b0;
                    if (dat_i[7] && (dat_i[5] | dat_i[4])) begin
                        state <= S_ST_A;
                        sda_o <= 1'b1;
                        cnt   <= prer_ext;
                    end else if (dat_i[5] | dat_i[4]) begin
                        state <= S_BT_A;
                        cnt   <= prer_p1;
                    end else begin
                        state    <= S_SP_A;
                        sda_o    <= 1'b0;
                        own_stop <= 1'b1;
                        cnt      <= prer_ext;
                    end
                end
            end else if (al_lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= S_IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                iflag <= 1'b1;
            end else begin
                case (state)
                    S_ST_A: if (done) begin
                        state <= S_ST_B; scl_o <= 1'b1; cnt <= prer_ext;
                    end
                    S_ST_B: if (done) begin
                        state <= S_ST_C; sda_o <= 1'b0; cnt <= prer_ext;
                    end
                    S_ST_C: if (done) begin
                        state <= S_ST_D; scl_o <= 1'b0; cnt <= prer_ext;
                    end
                    S_ST_D: if (done) begin
                        state <= S_BT_A; cnt <= prer_p1;
                    end
                    S_BT_A: begin
                        sda_o <= bval;
                        if (done) begin
                            state <= S_BT_B; scl_o <= 1'b1; cnt <= prer_ext;
                        end
                    end
                    S_BT_B: if (done) begin
                        state <= S_BT_C; cnt <= prer_ext;
                        if (!bitcnt[3] && !cmd.wr) rxsr <= {rxsr[6:0], sSda};
                        if (bitcnt[3] && cmd.wr)   rxack <= sSda;
                    end
                    S_BT_C: if (done) begin
                        state <= S_BT_D; scl_o <= 1'b0; cnt <= prer_ext;
                    end
                    S_BT_D: if (done) begin
                        if (bitcnt[3]) begin
                            if (cmd.sto) begin
                                state    <= S_SP_A;
                                sda_o    <= 1'b0;
                                own_stop <= 1'b1;
                                cnt      <= prer_ext;
                            end else begin
                                state <= S_IDLE;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                                if (cmd.rd) rxr <= rxsr;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            txsr   <= {txsr[6:0], 1'b0};
                            state  <= S_BT_A;
                            cnt    <= prer_p1;
                        end
                    end
                    S_SP_A: if (done) begin
                        state <= S_SP_B; scl_o <= 1'b1; cnt <= prer_ext;
                    end
                    S_SP_B: if (done) begin
                        state <= S_SP_C; sda_o <= 1'b1; cnt <= prer_ext;
                    end
                    S_SP_C: if (done) begin
                        state <= S_IDLE;
                        tip   <= 1'b0;
                        iflag <= 1'b1;
                        if (cmd.rd) rxr <= rxsr;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
