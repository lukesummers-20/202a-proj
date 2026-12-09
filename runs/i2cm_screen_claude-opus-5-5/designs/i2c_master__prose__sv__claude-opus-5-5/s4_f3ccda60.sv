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
        S_STA_A, S_STA_B, S_STA_C, S_STA_D,
        S_BIT_A, S_BIT_B, S_BIT_C, S_BIT_D,
        S_STO_A, S_STO_B, S_STO_C, S_STO_D
    } state_t;

    typedef struct packed {
        logic sta;
        logic sto;
        logic rd;
        logic wr;
        logic ack;
    } cmd_t;

    state_t      state;
    cmd_t        cmd;
    logic [15:0] prer;
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sr;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        sda_r;
    logic        tip, if_flag, al, rxack, busy;
    logic        scl_prev, sda_prev;

    logic en, ien;
    assign en  = ctr[7];
    assign ien = ctr[6];

    logic access, wb_wr;
    assign access = cyc_i & stb_i & ~ack_o;
    assign wb_wr  = access & we_i;

    logic cmd_go;
    assign cmd_go = wb_wr && (adr_i == 3'd4) && en &&
                    (dat_i[6] | dat_i[5] | dat_i[4]) &&
                    ((state == S_IDLE) || (state == S_HOLD));

    logic iack;
    assign iack = wb_wr && (adr_i == 3'd4) && dat_i[0];

    logic need_high;
    always_comb begin
        need_high = (state == S_STA_C) || (state == S_STA_D) ||
                    (state == S_BIT_C) || (state == S_BIT_D) ||
                    (state == S_STO_C) || (state == S_STO_D);
    end

    assign scl_o = (state == S_IDLE) | need_high;
    assign sda_o = sda_r;

    // bus condition detection
    logic start_det, stop_det;
    assign start_det = scl_prev & scl_i &  sda_prev & ~sda_i;
    assign stop_det  = scl_prev & scl_i & ~sda_prev &  sda_i;

    logic in_cmd;
    assign in_cmd = (state != S_IDLE) && (state != S_HOLD) &&
                    (state != S_STO_A) && (state != S_STO_B) &&
                    (state != S_STO_C) && (state != S_STO_D);

    logic al_bit, al_det;
    assign al_bit = ((state == S_BIT_C) || (state == S_BIT_D)) && scl_i &&
                    sda_r && !sda_i &&
                    (((bitcnt < 4'd8) && cmd.wr) || ((bitcnt == 4'd8) && cmd.rd));
    assign al_det = al_bit || (stop_det && in_cmd);

    logic bitval;
    always_comb begin
        if (bitcnt[3]) bitval = cmd.wr ? 1'b1 : cmd.ack;
        else           bitval = cmd.wr ? sr[7] : 1'b1;
    end

    logic stall, tick;
    assign stall = (need_high && !scl_i) || ((state == S_STA_C) && !sda_i);
    assign tick  = !stall && (cnt == 16'd0);

    // Wishbone interface and registers
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= access;
            inta_o <= if_flag & ien;
            if (access) begin
                case (adr_i)
                    3'd0: dat_o <= prer[7:0];
                    3'd1: dat_o <= prer[15:8];
                    3'd2: dat_o <= ctr;
                    3'd3: dat_o <= rxr;
                    3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, if_flag};
                    default: dat_o <= 8'h00;
                endcase
            end
            if (wb_wr) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= dat_i;
                    3'd3: txr        <= dat_i;
                    default: ;
                endcase
            end
        end
    end

    // bus monitor
    always_ff @(posedge clk) begin
        if (rst) begin
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            busy     <= 1'b0;
        end else begin
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;
        end
    end

    // main FSM
    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            cmd     <= '0;
            cnt     <= 16'd0;
            bitcnt  <= 4'd0;
            sda_r   <= 1'b1;
            sr      <= 8'h00;
            rxr     <= 8'h00;
            tip     <= 1'b0;
            if_flag <= 1'b0;
            al      <= 1'b0;
            rxack   <= 1'b0;
        end else begin
            if (iack) if_flag <= 1'b0;

            if (!en) begin
                state <= S_IDLE;
                sda_r <= 1'b1;
                tip   <= 1'b0;
            end else if (cmd_go) begin
                cmd.sta <= dat_i[7];
                cmd.sto <= dat_i[6];
                cmd.rd  <= dat_i[5];
                cmd.wr  <= dat_i[4];
                cmd.ack <= dat_i[3];
                sr      <= txr;
                bitcnt  <= 4'd0;
                cnt     <= prer;
                tip     <= dat_i[5] | dat_i[4];
                if (dat_i[7]) al <= 1'b0;
                if (dat_i[7] && (dat_i[5] | dat_i[4])) begin
                    if (state == S_HOLD) state <= S_STA_A;
                    else                 state <= S_STA_C;
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= S_BIT_A;
                end else begin
                    state <= S_STO_A;
                end
            end else if (al_det) begin
                state   <= S_IDLE;
                sda_r   <= 1'b1;
                tip     <= 1'b0;
                al      <= 1'b1;
                if_flag <= 1'b1;
            end else if (state == S_IDLE) begin
                sda_r <= 1'b1;
            end else if (state != S_HOLD) begin
                if (stall)          cnt <= prer;
                else if (!tick)     cnt <= cnt - 16'd1;
                else begin
                    cnt <= prer;
                    case (state)
                        S_STA_A: begin state <= S_STA_B; sda_r <= 1'b1; end
                        S_STA_B: state <= S_STA_C;
                        S_STA_C: begin state <= S_STA_D; sda_r <= 1'b0; end
                        S_STA_D: begin state <= S_BIT_A; bitcnt <= 4'd0; end
                        S_BIT_A: begin state <= S_BIT_B; sda_r <= bitval; end
                        S_BIT_B: state <= S_BIT_C;
                        S_BIT_C: state <= S_BIT_D;
                        S_BIT_D: begin
                            if (bitcnt == 4'd8) begin
                                rxack <= sda_i;
                                if (cmd.sto) begin
                                    state <= S_STO_A;
                                end else begin
                                    state   <= S_HOLD;
                                    tip     <= 1'b0;
                                    if_flag <= 1'b1;
                                    if (cmd.rd) rxr <= sr;
                                end
                                if (cmd.rd) rxr <= sr;
                            end else begin
                                sr     <= {sr[6:0], sda_i};
                                bitcnt <= bitcnt + 4'd1;
                                state  <= S_BIT_A;
                            end
                        end
                        S_STO_A: begin state <= S_STO_B; sda_r <= 1'b0; end
                        S_STO_B: state <= S_STO_C;
                        S_STO_C: begin state <= S_STO_D; sda_r <= 1'b1; end
                        S_STO_D: begin
                            state   <= S_IDLE;
                            sda_r   <= 1'b1;
                            tip     <= 1'b0;
                            if_flag <= 1'b1;
                        end
                        default: state <= S_IDLE;
                    endcase
                end
            end
        end
    end

endmodule
