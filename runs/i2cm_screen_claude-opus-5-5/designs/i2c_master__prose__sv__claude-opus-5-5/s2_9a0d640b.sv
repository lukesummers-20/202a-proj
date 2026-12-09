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
        S_IDLE, S_ST_A, S_ST_B, S_ST_C,
        S_B_L1, S_B_L2, S_B_H1, S_B_H2,
        S_E_L, S_SP_L, S_SP_1, S_SP_2, S_SP_3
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
    logic [7:0]  shift;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        rxack, busy, al, tip, irq;
    logic        scl_d, sda_d;

    logic        acc, wr_acc;
    logic        tick;
    logic        start_det, stop_det;
    logic        chk_bit, al_data, al_stop, al_evt;
    logic        in_stop;
    logic [7:0]  rdmux;

    always_comb begin
        acc       = cyc_i & stb_i;
        wr_acc    = acc & ~ack_o & we_i;
        tick      = (cnt == 16'd0);
        start_det = scl_i & scl_d & sda_d & ~sda_i;
        stop_det  = scl_i & scl_d & ~sda_d & sda_i;
        chk_bit   = (cmd.wr && (bitcnt < 4'd8)) || (cmd.rd && (bitcnt == 4'd8));
        al_data   = ((state == S_B_H1) || (state == S_B_H2)) && scl_i && sda_o && chk_bit && !sda_i;
        in_stop   = (state == S_SP_1) || (state == S_SP_2) || (state == S_SP_3);
        al_stop   = stop_det && (state != S_IDLE) && !in_stop;
        al_evt    = al_data || al_stop;
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = ctr;
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, irq};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            state  <= S_IDLE;
            cmd    <= '0;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            shift  <= 8'h00;
            cnt    <= 16'd0;
            bitcnt <= 4'd0;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            irq    <= 1'b0;
            scl_d  <= 1'b1;
            sda_d  <= 1'b1;
        end else begin
            ack_o  <= acc & ~ack_o;
            dat_o  <= rdmux;
            inta_o <= ctr[6] & irq;
            scl_d  <= scl_i;
            sda_d  <= sda_i;

            if (start_det)      busy <= 1'b1;
            else if (stop_det)  busy <= 1'b0;

            // ---------------- bit/byte controller ----------------
            case (state)
                S_IDLE: ;
                S_ST_A: begin
                    if (tick) begin state <= S_ST_B; scl_o <= 1'b1; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_ST_B: begin
                    if (!(scl_i && sda_i)) cnt <= prer;
                    else if (tick) begin state <= S_ST_C; sda_o <= 1'b0; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_ST_C: begin
                    if (tick) begin
                        state <= S_B_L1; scl_o <= 1'b0; cnt <= prer; bitcnt <= 4'd0;
                    end else cnt <= cnt - 16'd1;
                end
                S_B_L1: begin
                    if (tick) begin
                        state <= S_B_L2; cnt <= prer;
                        if (bitcnt == 4'd8) sda_o <= cmd.wr ? 1'b1 : cmd.ack;
                        else                sda_o <= cmd.wr ? shift[7] : 1'b1;
                    end else cnt <= cnt - 16'd1;
                end
                S_B_L2: begin
                    if (tick) begin state <= S_B_H1; scl_o <= 1'b1; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_B_H1: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin
                        state <= S_B_H2; cnt <= prer;
                        if (bitcnt < 4'd8) shift <= {shift[6:0], sda_i};
                        else if (cmd.wr)   rxack <= sda_i;
                    end else cnt <= cnt - 16'd1;
                end
                S_B_H2: begin
                    if (tick) begin
                        scl_o <= 1'b0; cnt <= prer;
                        if (bitcnt == 4'd8) state <= S_E_L;
                        else begin state <= S_B_L1; bitcnt <= bitcnt + 4'd1; end
                    end else cnt <= cnt - 16'd1;
                end
                S_E_L: begin
                    if (tick) begin
                        if (cmd.rd) rxr <= shift;
                        cnt <= prer;
                        if (cmd.sto) begin state <= S_SP_1; sda_o <= 1'b0; end
                        else begin state <= S_IDLE; tip <= 1'b0; irq <= 1'b1; end
                    end else cnt <= cnt - 16'd1;
                end
                S_SP_L: begin
                    if (tick) begin state <= S_SP_1; sda_o <= 1'b0; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_SP_1: begin
                    if (tick) begin state <= S_SP_2; scl_o <= 1'b1; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_SP_2: begin
                    if (!scl_i) cnt <= prer;
                    else if (tick) begin state <= S_SP_3; sda_o <= 1'b1; cnt <= prer; end
                    else cnt <= cnt - 16'd1;
                end
                S_SP_3: begin
                    if (tick) begin
                        state <= S_IDLE; tip <= 1'b0; irq <= 1'b1;
                        scl_o <= 1'b1; sda_o <= 1'b1;
                    end else cnt <= cnt - 16'd1;
                end
                default: state <= S_IDLE;
            endcase

            // ---------------- arbitration loss ----------------
            if (al_evt) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                tip   <= 1'b0;
                al    <= 1'b1;
                irq   <= 1'b1;
            end

            // ---------------- register writes ----------------
            if (wr_acc) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= dat_i;
                    3'd3: txr        <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) irq <= 1'b0;
                        if (dat_i[7]) al  <= 1'b0;
                        if (ctr[7] && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                            cmd.sta <= dat_i[7];
                            cmd.sto <= dat_i[6];
                            cmd.rd  <= dat_i[5];
                            cmd.wr  <= dat_i[4];
                            cmd.ack <= dat_i[3];
                            shift   <= txr;
                            cnt     <= prer;
                            bitcnt  <= 4'd0;
                            if (dat_i[5] || dat_i[4]) begin
                                tip <= 1'b1;
                                if (dat_i[7]) begin
                                    state <= S_ST_A;
                                    sda_o <= 1'b1;
                                end else begin
                                    state <= S_B_L1;
                                    scl_o <= 1'b0;
                                end
                            end else begin
                                state <= S_SP_L;
                                scl_o <= 1'b0;
                            end
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
