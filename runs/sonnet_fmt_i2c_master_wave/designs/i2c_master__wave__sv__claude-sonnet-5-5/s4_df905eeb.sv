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
        IDLE,
        STA0, STA_W, STA1, STA2,
        BL0, BL1, BW, BH0, BH1,
        STP_L0, STP_L1, STP_W, STP_H0, STP_H1
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic [7:0]  ctr, txr, rxr;
    logic        if_r, tip, al, busy, rxack;
    logic [16:0] cnt;
    logic [3:0]  bitn;
    logic [7:0]  sh;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        chk_en;
    logic        sda_prev, scl_prev;

    logic        acc, cr_wr, cmd_go, iack;
    logic        start_det, stop_det, stopping, tick, fin, al_now;
    logic [16:0] reload;
    logic [7:0]  rdmux;

    always_comb begin
        acc       = cyc_i & stb_i & ~ack_o;
        cr_wr     = acc & we_i & (adr_i == 3'd4);
        cmd_go    = cr_wr & (dat_i[6] | dat_i[5] | dat_i[4]) & ctr[7] & (state == IDLE);
        iack      = cr_wr & dat_i[0];
        start_det = scl_i & scl_prev & ~sda_i & sda_prev;
        stop_det  = scl_i & scl_prev & sda_i & ~sda_prev;
        stopping  = (state == STP_L0) | (state == STP_L1) | (state == STP_W) |
                    (state == STP_H0) | (state == STP_H1);
        tick      = (cnt == 17'd0);
        reload    = {1'b0, prer} + 17'd1;
        fin       = ((state == BH1) & tick & (bitn == 4'd8) & ~cmd_sto) |
                    ((state == STP_H1) & tick);
        al_now    = (chk_en & ~sda_i & scl_i &
                     ((state == BW) | (state == BH0) | (state == BH1))) |
                    (stop_det & (state != IDLE) & ~stopping);
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = ctr;
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, if_r};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        sda_prev <= sda_i;
        scl_prev <= scl_i;

        if (rst) begin
            prer    <= 16'hFFFF;
            ctr     <= 8'h00;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            if_r    <= 1'b0;
            tip     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            cnt     <= 17'd0;
            bitn    <= 4'd0;
            sh      <= 8'h00;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            chk_en  <= 1'b0;
            state   <= IDLE;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            inta_o  <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;

            if (acc & we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: ctr        <= dat_i;
                    3'd3: txr        <= dat_i;
                    default: ;
                endcase
            end
            if (acc & ~we_i) dat_o <= rdmux;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            if (iack) if_r <= 1'b0;

            case (state)
                IDLE: begin
                    if (cmd_go) begin
                        cmd_sto <= dat_i[6];
                        cmd_rd  <= dat_i[5];
                        cmd_wr  <= dat_i[4];
                        cmd_ack <= dat_i[3];
                        tip     <= dat_i[5] | dat_i[4];
                        sh      <= txr;
                        bitn    <= 4'd0;
                        cnt     <= reload;
                        if (dat_i[7]) begin
                            al    <= 1'b0;
                            sda_o <= 1'b1;
                            state <= STA0;
                        end else if (dat_i[5] | dat_i[4]) begin
                            scl_o <= 1'b0;
                            state <= BL0;
                        end else begin
                            scl_o <= 1'b0;
                            state <= STP_L0;
                        end
                    end
                end

                STA0: begin
                    if (tick) begin
                        scl_o <= 1'b1;
                        state <= STA_W;
                    end else cnt <= cnt - 17'd1;
                end
                STA_W: begin
                    if (scl_i) begin
                        state <= STA1;
                        cnt   <= reload;
                    end
                end
                STA1: begin
                    if (tick) begin
                        sda_o <= 1'b0;
                        state <= STA2;
                        cnt   <= reload;
                    end else cnt <= cnt - 17'd1;
                end
                STA2: begin
                    if (tick) begin
                        scl_o <= 1'b0;
                        state <= BL0;
                        cnt   <= reload;
                    end else cnt <= cnt - 17'd1;
                end

                BL0: begin
                    if (tick) begin
                        if (bitn < 4'd8) begin
                            if (cmd_wr) begin
                                sda_o  <= sh[7];
                                chk_en <= sh[7];
                            end else begin
                                sda_o  <= 1'b1;
                                chk_en <= 1'b0;
                            end
                        end else begin
                            if (cmd_wr) begin
                                sda_o  <= 1'b1;
                                chk_en <= 1'b0;
                            end else begin
                                sda_o  <= cmd_ack;
                                chk_en <= cmd_ack;
                            end
                        end
                        state <= BL1;
                        cnt   <= reload;
                    end else cnt <= cnt - 17'd1;
                end
                BL1: begin
                    if (tick) begin
                        scl_o <= 1'b1;
                        state <= BW;
                    end else cnt <= cnt - 17'd1;
                end
                BW: begin
                    if (scl_i) begin
                        state <= BH0;
                        cnt   <= reload;
                    end
                end
                BH0: begin
                    if (tick) begin
                        if (bitn < 4'd8) begin
                            if (cmd_rd) sh <= {sh[6:0], sda_i};
                        end else if (cmd_wr) begin
                            rxack <= sda_i;
                        end
                        state <= BH1;
                        cnt   <= reload;
                    end else cnt <= cnt - 17'd1;
                end
                BH1: begin
                    if (tick) begin
                        scl_o <= 1'b0;
                        if (bitn == 4'd8) begin
                            if (cmd_sto) begin
                                state <= STP_L0;
                                cnt   <= reload;
                            end else begin
                                state <= IDLE;
                            end
                        end else begin
                            bitn <= bitn + 4'd1;
                            if (cmd_wr) sh <= {sh[6:0], 1'b0};
                            state <= BL0;
                            cnt   <= reload;
                        end
                    end else cnt <= cnt - 17'd1;
                end

                STP_L0: begin
                    if (tick) begin
                        sda_o  <= 1'b0;
                        chk_en <= 1'b0;
                        state  <= STP_L1;
                        cnt    <= reload;
                    end else cnt <= cnt - 17'd1;
                end
                STP_L1: begin
                    if (tick) begin
                        scl_o <= 1'b1;
                        state <= STP_W;
                    end else cnt <= cnt - 17'd1;
                end
                STP_W: begin
                    if (scl_i) begin
                        state <= STP_H0;
                        cnt   <= reload;
                    end
                end
                STP_H0: begin
                    if (tick) begin
                        sda_o <= 1'b1;
                        state <= STP_H1;
                        cnt   <= reload;
                    end else cnt <= cnt - 17'd1;
                end
                STP_H1: begin
                    if (tick) state <= IDLE;
                    else      cnt <= cnt - 17'd1;
                end

                default: state <= IDLE;
            endcase

            if (fin) begin
                if_r <= 1'b1;
                tip  <= 1'b0;
                if (cmd_rd) rxr <= sh;
            end

            if (al_now) begin
                state  <= IDLE;
                scl_o  <= 1'b1;
                sda_o  <= 1'b1;
                tip    <= 1'b0;
                al     <= 1'b1;
                if_r   <= 1'b1;
                chk_en <= 1'b0;
            end

            inta_o <= if_r & ctr[6];
        end
    end

endmodule
