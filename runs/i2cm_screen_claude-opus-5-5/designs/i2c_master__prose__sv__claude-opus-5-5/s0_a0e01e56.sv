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
        S_IDLE, S_STA_A, S_STA_B, S_STA_C, S_STA_D,
        S_BIT_L1, S_BIT_H, S_BIT_L0,
        S_STP_0, S_STP_1, S_STP_2, S_STP_3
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
    logic [7:0]  shreg;
    logic [3:0]  bitcnt;
    logic [16:0] cnt;
    logic        active;
    logic        irq;
    logic        al;
    logic        rxack;
    logic        busy;
    logic        scl_prev, sda_prev;

    logic        wb_acc, wr_en, wr_cr, cmd_go;
    logic [16:0] p1, p2;
    logic        sto_det, sta_det;
    logic        in_stop, al_stop, al_bit;
    logic        tip;
    logic [7:0]  sr;

    function automatic logic bitval(input logic [3:0] bc, input logic [7:0] sr_v,
                                    input logic wr, input logic ackb);
        if (bc == 4'd8) bitval = wr ? 1'b1 : ackb;
        else            bitval = wr ? sr_v[7] : 1'b1;
    endfunction

    always_comb begin
        wb_acc  = cyc_i & stb_i & ~ack_o;
        wr_en   = wb_acc & we_i;
        wr_cr   = wr_en & (adr_i == 3'd4);
        cmd_go  = wr_cr & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]);
        p1      = {1'b0, prer};
        p2      = {prer, 1'b1};
        sto_det = scl_i & scl_prev & ~sda_prev & sda_i;
        sta_det = scl_i & scl_prev & sda_prev & ~sda_i;
        in_stop = (state == S_STP_0) || (state == S_STP_1) ||
                  (state == S_STP_2) || (state == S_STP_3);
        al_stop = active & ~in_stop & sto_det;
        al_bit  = (state == S_BIT_H) & scl_i & sda_o & ~sda_i &
                  ((cmd.wr & (bitcnt < 4'd8)) | (cmd.rd & (bitcnt == 4'd8)));
        tip     = active & (cmd.rd | cmd.wr);
        sr      = {rxack, busy, al, 3'b000, tip, irq};
    end

    // bus interface
    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= wb_acc;
            inta_o <= irq & ctr[6];
            if (wb_acc) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= ctr;
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= sr;
                    default: dat_o <= 8'h00;
                endcase
            end
            if (wr_en) begin
                case (adr_i)
                    3'd0:    prer[7:0]  <= dat_i;
                    3'd1:    prer[15:8] <= dat_i;
                    3'd2:    ctr        <= dat_i;
                    3'd3:    txr        <= dat_i;
                    default: ;
                endcase
            end
        end
    end

    // core
    always_ff @(posedge clk) begin
        if (rst) begin
            state    <= S_IDLE;
            cmd      <= '0;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            cnt      <= '0;
            active   <= 1'b0;
            irq      <= 1'b0;
            al       <= 1'b0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            bitcnt   <= 4'd0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            if (sta_det)      busy <= 1'b1;
            else if (sto_det) busy <= 1'b0;

            if (wr_cr & dat_i[0]) irq <= 1'b0;

            if (al_stop || al_bit) begin
                state  <= S_IDLE;
                scl_o  <= 1'b1;
                sda_o  <= 1'b1;
                active <= 1'b0;
                al     <= 1'b1;
                irq    <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (cmd_go) begin
                            cmd.sta <= dat_i[7];
                            cmd.sto <= dat_i[6];
                            cmd.rd  <= dat_i[5];
                            cmd.wr  <= dat_i[4];
                            cmd.ack <= dat_i[3];
                            active  <= 1'b1;
                            shreg   <= txr;
                            bitcnt  <= 4'd0;
                            cnt     <= p1;
                            if (dat_i[7]) al <= 1'b0;
                            if (dat_i[7] & (dat_i[5] | dat_i[4])) begin
                                state <= S_STA_A;
                                sda_o <= 1'b1;
                            end else if (dat_i[5] | dat_i[4]) begin
                                state <= S_BIT_L1;
                                sda_o <= dat_i[4] ? txr[7] : 1'b1;
                            end else begin
                                state <= S_STP_0;
                                scl_o <= 1'b0;
                            end
                        end
                    end
                    S_STA_A: begin
                        if (cnt == 0) begin
                            state <= S_STA_B;
                            scl_o <= 1'b1;
                            cnt   <= p1;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_STA_B: begin
                        if (scl_i) begin
                            if (cnt == 0) begin
                                state <= S_STA_C;
                                sda_o <= 1'b0;
                                cnt   <= p1;
                            end else cnt <= cnt - 1'b1;
                        end
                    end
                    S_STA_C: begin
                        if (cnt == 0) begin
                            state <= S_STA_D;
                            scl_o <= 1'b0;
                            cnt   <= p1;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_STA_D: begin
                        if (cnt == 0) begin
                            state <= S_BIT_L1;
                            sda_o <= bitval(bitcnt, shreg, cmd.wr, cmd.ack);
                            cnt   <= p1;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_BIT_L1: begin
                        if (cnt == 0) begin
                            state <= S_BIT_H;
                            scl_o <= 1'b1;
                            cnt   <= p2;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_BIT_H: begin
                        if (scl_i) begin
                            if (cnt == 0) begin
                                state <= S_BIT_L0;
                                scl_o <= 1'b0;
                                cnt   <= p1;
                                if (bitcnt < 4'd8) begin
                                    shreg <= {shreg[6:0], sda_i};
                                    if (bitcnt == 4'd7 && cmd.rd)
                                        rxr <= {shreg[6:0], sda_i};
                                end else begin
                                    rxack <= sda_i;
                                end
                                bitcnt <= bitcnt + 1'b1;
                            end else cnt <= cnt - 1'b1;
                        end
                    end
                    S_BIT_L0: begin
                        if (cnt == 0) begin
                            cnt <= p1;
                            if (bitcnt == 4'd9) begin
                                if (cmd.sto) begin
                                    state <= S_STP_1;
                                    sda_o <= 1'b0;
                                end else begin
                                    state  <= S_IDLE;
                                    active <= 1'b0;
                                    irq    <= 1'b1;
                                end
                            end else begin
                                state <= S_BIT_L1;
                                sda_o <= bitval(bitcnt, shreg, cmd.wr, cmd.ack);
                            end
                        end else cnt <= cnt - 1'b1;
                    end
                    S_STP_0: begin
                        if (cnt == 0) begin
                            state <= S_STP_1;
                            sda_o <= 1'b0;
                            cnt   <= p1;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_STP_1: begin
                        if (cnt == 0) begin
                            state <= S_STP_2;
                            scl_o <= 1'b1;
                            cnt   <= p1;
                        end else cnt <= cnt - 1'b1;
                    end
                    S_STP_2: begin
                        if (scl_i) begin
                            if (cnt == 0) begin
                                state <= S_STP_3;
                                sda_o <= 1'b1;
                                cnt   <= p1;
                            end else cnt <= cnt - 1'b1;
                        end
                    end
                    S_STP_3: begin
                        if (cnt == 0) begin
                            state  <= S_IDLE;
                            active <= 1'b0;
                            irq    <= 1'b1;
                        end else cnt <= cnt - 1'b1;
                    end
                    default: begin
                        state <= S_IDLE;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
