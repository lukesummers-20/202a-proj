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
        S_IDLE, S_R0, S_S1, S_S2, S_A, S_B, S_C, S_D, S_T0, S_T1, S_T2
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
    logic [7:0]  ctr;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  sr;
    logic [15:0] cnt;
    logic [3:0]  bit_idx;
    logic        rxack, busy, al, tip, irq;
    logic        held;
    logic        scl_r, sda_r;
    logic        scl_d, sda_d;

    logic        acc;
    logic        start_det, stop_det;
    logic        bitval;
    logic        chk;
    logic        al_cond;

    assign scl_o = scl_r;
    assign sda_o = sda_r;

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        start_det = scl_d & scl_i & sda_d & ~sda_i;
        stop_det  = scl_d & scl_i & ~sda_d & sda_i;
        if (bit_idx < 4'd8) bitval = cmd.wr ? sr[7] : 1'b1;
        else                bitval = cmd.wr ? 1'b1 : cmd.ack;
        chk = sda_r & ((cmd.wr & (bit_idx < 4'd8)) | (cmd.rd & (bit_idx == 4'd8)));
        al_cond = (((state == S_C) || (state == S_D)) && chk && scl_i && !sda_i) ||
                  (stop_det && (state == S_R0 || state == S_S1 || state == S_S2 ||
                                state == S_A  || state == S_B  || state == S_C  ||
                                state == S_D));
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            cmd     <= '0;
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sr      <= 8'h00;
            cnt     <= 16'h0;
            bit_idx <= 4'd0;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            irq     <= 1'b0;
            held    <= 1'b0;
            scl_r   <= 1'b1;
            sda_r   <= 1'b1;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            inta_o  <= 1'b0;
        end else begin
            ack_o  <= acc;
            scl_d  <= scl_i;
            sda_d  <= sda_i;
            inta_o <= irq & ctr[6];
            if (start_det)      busy <= 1'b1;
            else if (stop_det)  busy <= 1'b0;

            // ---------------- FSM ----------------
            case (state)
                S_IDLE: begin
                    if (!ctr[7]) begin
                        scl_r <= 1'b1;
                        sda_r <= 1'b1;
                        held  <= 1'b0;
                    end
                end
                S_R0: begin
                    if (cnt == 16'd0) begin
                        state <= S_S1; scl_r <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_S1: begin
                    if (scl_i & sda_i) begin
                        if (cnt == 16'd0) begin
                            state <= S_S2; sda_r <= 1'b0; cnt <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                S_S2: begin
                    if (cnt == 16'd0) begin
                        state <= S_A; scl_r <= 1'b0; held <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_A: begin
                    if (cnt == 16'd0) begin
                        cnt <= prer;
                        if (bit_idx == 4'd9) begin
                            if (cmd.sto) begin
                                state <= S_T0; sda_r <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                irq   <= 1'b1;
                                tip   <= 1'b0;
                                if (cmd.rd) rxr <= sr;
                            end
                        end else begin
                            state <= S_B; sda_r <= bitval;
                        end
                    end else cnt <= cnt - 16'd1;
                end
                S_B: begin
                    if (cnt == 16'd0) begin
                        state <= S_C; scl_r <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_C: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            if (bit_idx < 4'd8) sr <= {sr[6:0], sda_i};
                            else if (cmd.wr)    rxack <= sda_i;
                            state <= S_D; cnt <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                S_D: begin
                    if (cnt == 16'd0) begin
                        state <= S_A; scl_r <= 1'b0; bit_idx <= bit_idx + 4'd1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_T0: begin
                    if (cnt == 16'd0) begin
                        state <= S_T1; scl_r <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_T1: begin
                    if (scl_i) begin
                        if (cnt == 16'd0) begin
                            state <= S_T2; sda_r <= 1'b1; cnt <= prer;
                        end else cnt <= cnt - 16'd1;
                    end
                end
                S_T2: begin
                    if (cnt == 16'd0) begin
                        state <= S_IDLE;
                        held  <= 1'b0;
                        irq   <= 1'b1;
                        tip   <= 1'b0;
                        if (cmd.rd) rxr <= sr;
                    end else cnt <= cnt - 16'd1;
                end
                default: state <= S_IDLE;
            endcase

            // ---------------- register bus ----------------
            if (acc) begin
                if (!we_i) begin
                    case (adr_i)
                        3'd0: dat_o <= prer[7:0];
                        3'd1: dat_o <= prer[15:8];
                        3'd2: dat_o <= ctr;
                        3'd3: dat_o <= rxr;
                        3'd4: dat_o <= {rxack, busy, al, 3'b000, tip, irq};
                        default: dat_o <= 8'h00;
                    endcase
                end else begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: ctr        <= dat_i;
                        3'd3: txr        <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) irq <= 1'b0;
                            if (dat_i[7]) al  <= 1'b0;
                            if (ctr[7] && (dat_i[6] | dat_i[5] | dat_i[4]) && state == S_IDLE) begin
                                cmd.sto <= dat_i[6];
                                cmd.rd  <= dat_i[5];
                                cmd.wr  <= dat_i[4];
                                cmd.ack <= dat_i[3];
                                cnt     <= prer;
                                if (dat_i[5] | dat_i[4]) begin
                                    tip     <= 1'b1;
                                    bit_idx <= 4'd0;
                                    if (dat_i[4]) sr <= txr;
                                    if (dat_i[7]) begin
                                        if (held) begin
                                            state <= S_R0; sda_r <= 1'b1; scl_r <= 1'b0;
                                        end else begin
                                            state <= S_S1; sda_r <= 1'b1; scl_r <= 1'b1;
                                        end
                                    end else if (held) begin
                                        state <= S_B;
                                        sda_r <= dat_i[4] ? txr[7] : 1'b1;
                                    end else begin
                                        state <= S_A; scl_r <= 1'b0;
                                    end
                                end else begin
                                    bit_idx <= 4'd9;
                                    if (held) begin
                                        state <= S_T0; sda_r <= 1'b0;
                                    end else begin
                                        state <= S_A; scl_r <= 1'b0;
                                    end
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // ---------------- arbitration lost ----------------
            if (al_cond) begin
                state <= S_IDLE;
                scl_r <= 1'b1;
                sda_r <= 1'b1;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                irq   <= 1'b1;
            end
        end
    end

endmodule
