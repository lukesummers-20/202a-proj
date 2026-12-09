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
        S_IDLE, S_RS0, S_STA_A, S_STA_B, S_STA_C,
        S_BIT0, S_BIT1, S_BIT2, S_BIT3,
        S_SPA, S_SPB, S_SPC, S_SPD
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
    logic [3:0]  cnt;
    logic [15:0] tmr;
    logic        rx_bit;
    logic        rxack, busy, al, tip, iflag;
    logic        hold;
    logic        scl_q, sda_q;

    logic        acc, wr_acc, start_cmd, chk, arb_bit, arb_stop, al_evt;
    logic        stop_det, start_det, tdone;
    logic [7:0]  status;

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        wr_acc    = acc & we_i;
        start_cmd = wr_acc && (adr_i == 3'd4) && ctr[7] &&
                    (dat_i[6] | dat_i[5] | dat_i[4]) && (state == S_IDLE);
        chk       = (cmd.wr && (cnt < 4'd8)) || (cmd.rd && (cnt == 4'd8) && cmd.ack);
        arb_bit   = ((state == S_BIT1) || (state == S_BIT2)) && chk && sda_o && scl_i && !sda_i;
        stop_det  = scl_q & scl_i & ~sda_q & sda_i;
        start_det = scl_q & scl_i & sda_q & ~sda_i;
        arb_stop  = stop_det && (state != S_IDLE) && (state != S_STA_A) && (state != S_SPD);
        al_evt    = arb_bit | arb_stop;
        tdone     = (tmr == 16'd0);
        status    = {rxack, busy, al, 3'b000, tip, iflag};
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            cmd    <= '0;
            prer   <= 16'hFFFF;
            ctr    <= 8'h00;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sr     <= 8'h00;
            cnt    <= 4'd0;
            tmr    <= 16'd0;
            rx_bit <= 1'b1;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            iflag  <= 1'b0;
            hold   <= 1'b0;
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
        end else begin
            // line history / bus busy
            scl_q <= scl_i;
            sda_q <= sda_i;
            if (start_det) busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // command FSM
            if (al_evt) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
                hold  <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (start_cmd) begin
                            cmd <= '{sta: dat_i[7], sto: dat_i[6], rd: dat_i[5],
                                     wr: dat_i[4], ack: dat_i[3]};
                            sr  <= txr;
                            cnt <= 4'd0;
                            tmr <= prer;
                            tip <= dat_i[5] | dat_i[4];
                            if (dat_i[7]) begin
                                al <= 1'b0;
                                if (hold) begin
                                    state <= S_RS0;
                                    sda_o <= 1'b1;
                                end else begin
                                    state <= S_STA_A;
                                    scl_o <= 1'b1;
                                    sda_o <= 1'b1;
                                end
                            end else if (dat_i[5] | dat_i[4]) begin
                                state <= S_BIT0;
                                scl_o <= 1'b0;
                                sda_o <= dat_i[4] ? txr[7] : 1'b1;
                            end else begin
                                if (!scl_o) begin
                                    state <= S_SPB;
                                    sda_o <= 1'b0;
                                end else begin
                                    state <= S_SPA;
                                    scl_o <= 1'b0;
                                end
                            end
                        end
                    end
                    S_RS0: begin
                        if (tdone) begin
                            state <= S_STA_A;
                            scl_o <= 1'b1;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_STA_A: begin
                        if (scl_i && sda_i && (hold || !busy)) begin
                            if (tdone) begin
                                state <= S_STA_B;
                                sda_o <= 1'b0;
                                hold  <= 1'b1;
                                tmr   <= prer;
                            end else tmr <= tmr - 16'd1;
                        end else tmr <= prer;
                    end
                    S_STA_B: begin
                        if (tdone) begin
                            state <= S_STA_C;
                            scl_o <= 1'b0;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_STA_C: begin
                        if (tdone) begin
                            state <= S_BIT0;
                            cnt   <= 4'd0;
                            sda_o <= cmd.wr ? sr[7] : 1'b1;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_BIT0: begin
                        if (tdone) begin
                            state <= S_BIT1;
                            scl_o <= 1'b1;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_BIT1: begin
                        if (scl_i) begin
                            if (tdone) begin
                                state  <= S_BIT2;
                                rx_bit <= sda_i;
                                tmr    <= prer;
                            end else tmr <= tmr - 16'd1;
                        end
                    end
                    S_BIT2: begin
                        if (tdone) begin
                            state <= S_BIT3;
                            scl_o <= 1'b0;
                            tmr   <= prer;
                            if (cnt < 4'd8) sr <= {sr[6:0], rx_bit};
                            else if (cmd.wr) rxack <= rx_bit;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_BIT3: begin
                        if (tdone) begin
                            tmr <= prer;
                            if (cnt == 4'd8) begin
                                if (cmd.rd) rxr <= sr;
                                if (cmd.sto) begin
                                    state <= S_SPB;
                                    sda_o <= 1'b0;
                                end else begin
                                    state <= S_IDLE;
                                    tip   <= 1'b0;
                                    iflag <= 1'b1;
                                end
                            end else begin
                                state <= S_BIT0;
                                cnt   <= cnt + 4'd1;
                                if (cnt == 4'd7) sda_o <= cmd.wr ? 1'b1 : cmd.ack;
                                else             sda_o <= cmd.wr ? sr[7] : 1'b1;
                            end
                        end else tmr <= tmr - 16'd1;
                    end
                    S_SPA: begin
                        if (tdone) begin
                            state <= S_SPB;
                            sda_o <= 1'b0;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_SPB: begin
                        if (tdone) begin
                            state <= S_SPC;
                            scl_o <= 1'b1;
                            tmr   <= prer;
                        end else tmr <= tmr - 16'd1;
                    end
                    S_SPC: begin
                        if (scl_i) begin
                            if (tdone) begin
                                state <= S_SPD;
                                sda_o <= 1'b1;
                                tmr   <= prer;
                            end else tmr <= tmr - 16'd1;
                        end
                    end
                    S_SPD: begin
                        if (tdone) begin
                            state <= S_IDLE;
                            tip   <= 1'b0;
                            iflag <= 1'b1;
                            hold  <= 1'b0;
                        end else tmr <= tmr - 16'd1;
                    end
                    default: begin
                        state <= S_IDLE;
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                endcase
            end

            // register bus
            ack_o <= acc;
            if (acc) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= ctr;
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= status;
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
        end
    end

endmodule
