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
        S_IDLE, S_STA0, S_STA1, S_STA2, S_STA3,
        S_L1, S_L2, S_L3, S_H1, S_H2,
        S_STO0, S_STO1, S_STO2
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
    logic [7:0]  rxsh;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        own_bit;
    logic        tip, if_flag, al, busy, rxack;
    logic        scl_q, sda_q;

    logic        access, wr_acc, rd_acc, cmd_write, en;
    logic        start_det, stop_det, wait_state, in_stop;
    logic [7:0]  sr;
    logic [7:0]  rd_mux;

    always_comb begin
        access     = cyc_i & stb_i & ~ack_o;
        wr_acc     = access & we_i;
        rd_acc     = access & ~we_i;
        cmd_write  = wr_acc & (adr_i == 3'd4);
        en         = ctr[7];
        start_det  = scl_q & scl_i & sda_q & ~sda_i;
        stop_det   = scl_q & scl_i & ~sda_q & sda_i;
        wait_state = (state == S_STA2) || (state == S_H1) || (state == S_STO2);
        in_stop    = (state == S_STO0) || (state == S_STO1) || (state == S_STO2);
        sr         = {rxack, busy, al, 3'b000, tip, if_flag};
        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = ctr;
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = sr;
            default: rd_mux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            inta_o  <= 1'b0;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            rxsh    <= 8'h00;
            bitcnt  <= 4'd0;
            cnt     <= 16'd0;
            own_bit <= 1'b0;
            tip     <= 1'b0;
            if_flag <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            cmd     <= '0;
            state   <= S_IDLE;
        end else begin
            // ---------------- register bus ----------------
            ack_o <= access;
            if (rd_acc) dat_o <= rd_mux;
            if (wr_acc) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= {dat_i[7:6], 6'b0};
                    3'd3: txr        <= dat_i;
                    default: ;
                endcase
            end

            // ---------------- bus monitor ----------------
            scl_q <= scl_i;
            sda_q <= sda_i;
            if (start_det) busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // ---------------- interrupt ack ----------------
            if (cmd_write && dat_i[0]) if_flag <= 1'b0;

            // ---------------- FSM ----------------
            if (state == S_IDLE) begin
                if (cmd_write && en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                    cmd.sta <= dat_i[7];
                    cmd.sto <= dat_i[6];
                    cmd.rd  <= dat_i[5];
                    cmd.wr  <= dat_i[4];
                    cmd.ack <= dat_i[3];
                    shreg   <= txr;
                    bitcnt  <= 4'd0;
                    cnt     <= prer;
                    tip     <= dat_i[5] | dat_i[4];
                    if (dat_i[7]) al <= 1'b0;
                    if (dat_i[7])
                        state <= S_STA0;
                    else if (dat_i[5] | dat_i[4])
                        state <= S_L1;
                    else
                        state <= S_STO0;
                end
            end else begin
                if (wait_state && !scl_i) begin
                    cnt <= prer;
                end else if (cnt != 16'd0) begin
                    cnt <= cnt - 16'd1;
                end else begin
                    cnt <= prer;
                    case (state)
                        S_STA0: begin sda_o <= 1'b1; state <= S_STA1; end
                        S_STA1: begin scl_o <= 1'b1; state <= S_STA2; end
                        S_STA2: begin sda_o <= 1'b0; state <= S_STA3; end
                        S_STA3: begin scl_o <= 1'b0; state <= S_L1;   end
                        S_L1: begin
                            if (bitcnt < 4'd8) begin
                                sda_o   <= cmd.wr ? shreg[7] : 1'b1;
                                own_bit <= cmd.wr & shreg[7];
                            end else begin
                                sda_o   <= cmd.rd ? cmd.ack : 1'b1;
                                own_bit <= cmd.rd & cmd.ack;
                            end
                            state <= S_L2;
                        end
                        S_L2: state <= S_L3;
                        S_L3: begin scl_o <= 1'b1; state <= S_H1; end
                        S_H1: begin
                            if (bitcnt < 4'd8)
                                rxsh <= {rxsh[6:0], sda_i};
                            else if (cmd.wr)
                                rxack <= sda_i;
                            state <= S_H2;
                        end
                        S_H2: begin
                            scl_o <= 1'b0;
                            if (bitcnt < 4'd8) begin
                                shreg  <= {shreg[6:0], 1'b0};
                                bitcnt <= bitcnt + 4'd1;
                                state  <= S_L1;
                            end else begin
                                if (cmd.rd) rxr <= rxsh;
                                if (cmd.sto) begin
                                    state <= S_STO0;
                                end else begin
                                    state   <= S_IDLE;
                                    tip     <= 1'b0;
                                    if_flag <= 1'b1;
                                end
                            end
                        end
                        S_STO0: begin sda_o <= 1'b0; state <= S_STO1; end
                        S_STO1: begin scl_o <= 1'b1; state <= S_STO2; end
                        S_STO2: begin
                            sda_o   <= 1'b1;
                            state   <= S_IDLE;
                            tip     <= 1'b0;
                            if_flag <= 1'b1;
                        end
                        default: state <= S_IDLE;
                    endcase
                end

                // ---------------- arbitration lost ----------------
                if ((((state == S_H1) || (state == S_H2)) && scl_i && own_bit && !sda_i) ||
                    (stop_det && !in_stop)) begin
                    state   <= S_IDLE;
                    scl_o   <= 1'b1;
                    sda_o   <= 1'b1;
                    tip     <= 1'b0;
                    al      <= 1'b1;
                    if_flag <= 1'b1;
                end
            end

            // ---------------- interrupt output ----------------
            inta_o <= if_flag & ctr[6];
        end
    end

endmodule
