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
        S_IDLE, S_HOLD, S_RS1, S_ST1, S_ST2,
        S_B1, S_B2, S_B3, S_B4, S_ENDL,
        S_SP1, S_SP2, S_SP3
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
    logic        en, ien;
    logic [7:0]  txr, rxr, shreg;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        cmd_active;
    logic        chk;
    logic        rxack, busy, al, tip, iflag;
    logic        scl_prev, sda_prev;

    logic wb_acc, wb_wr, cr_wr, new_cmd, cnt_done;
    logic start_det, stop_det, lost, held;
    logic bitval, chkval;
    logic [7:0] rdmux;

    always_comb begin
        wb_acc    = cyc_i & stb_i & ~ack_o;
        wb_wr     = wb_acc & we_i;
        cr_wr     = wb_wr & (adr_i == 3'd4);
        new_cmd   = cr_wr & en & (dat_i[6] | dat_i[5] | dat_i[4]);
        cnt_done  = (cnt == 16'd0);
        start_det = scl_prev & scl_i & sda_prev & ~sda_i;
        stop_det  = scl_prev & scl_i & ~sda_prev & sda_i;
        held      = (state != S_IDLE);
        lost      = (((state == S_B3) || (state == S_B4)) & chk & scl_i & ~sda_i) |
                    (stop_det & ~((state == S_SP2) || (state == S_SP3)));
        if (bitcnt < 4'd8) begin
            bitval = cmd.wr ? shreg[7] : 1'b1;
            chkval = cmd.wr & shreg[7];
        end else begin
            bitval = cmd.wr ? 1'b1 : cmd.ack;
            chkval = cmd.rd & cmd.ack;
        end
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {en, ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b0, tip, iflag};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            ack_o      <= 1'b0;
            dat_o      <= 8'h00;
            inta_o     <= 1'b0;
            scl_o      <= 1'b1;
            sda_o      <= 1'b1;
            state      <= S_IDLE;
            cmd        <= '0;
            prer       <= 16'hFFFF;
            en         <= 1'b0;
            ien        <= 1'b0;
            txr        <= 8'h00;
            rxr        <= 8'h00;
            shreg      <= 8'h00;
            bitcnt     <= 4'd0;
            cnt        <= 16'd0;
            cmd_active <= 1'b0;
            chk        <= 1'b0;
            rxack      <= 1'b0;
            busy       <= 1'b0;
            al         <= 1'b0;
            tip        <= 1'b0;
            iflag      <= 1'b0;
            scl_prev   <= 1'b1;
            sda_prev   <= 1'b1;
        end else begin
            ack_o <= wb_acc;
            if (wb_acc) dat_o <= rdmux;

            if (wb_wr) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    default: ;
                endcase
            end
            if (cr_wr) begin
                if (dat_i[0]) iflag <= 1'b0;
                if (dat_i[7]) al    <= 1'b0;
            end

            inta_o   <= iflag & ien;
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            if (cnt != 16'd0) cnt <= cnt - 16'd1;

            if (new_cmd) begin
                cmd        <= '{sta: dat_i[7], sto: dat_i[6], rd: dat_i[5],
                                wr: dat_i[4], ack: dat_i[3]};
                cmd_active <= 1'b1;
                tip        <= dat_i[5] | dat_i[4];
                shreg      <= txr;
                bitcnt     <= 4'd0;
                cnt        <= prer;
                chk        <= 1'b0;
                if (dat_i[7]) begin
                    if (held) begin
                        state <= S_RS1;
                        sda_o <= 1'b1;
                        scl_o <= 1'b0;
                    end else begin
                        state <= S_ST1;
                        sda_o <= 1'b1;
                        scl_o <= 1'b1;
                    end
                end else if (dat_i[5] | dat_i[4]) begin
                    state <= S_B1;
                    scl_o <= 1'b0;
                end else begin
                    if (held) begin
                        state <= S_SP1;
                        scl_o <= 1'b0;
                        sda_o <= 1'b0;
                    end else begin
                        state <= S_ENDL;
                        scl_o <= 1'b0;
                    end
                end
            end else if (cmd_active && lost) begin
                state      <= S_IDLE;
                scl_o      <= 1'b1;
                sda_o      <= 1'b1;
                cmd_active <= 1'b0;
                tip        <= 1'b0;
                al         <= 1'b1;
                iflag      <= 1'b1;
                chk        <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        scl_o <= 1'b1;
                        sda_o <= 1'b1;
                    end
                    S_HOLD: begin
                        scl_o <= 1'b0;
                    end
                    S_RS1: if (cnt_done) begin
                        state <= S_ST1;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                    S_ST1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_done) begin
                            state <= S_ST2;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end
                    end
                    S_ST2: if (cnt_done) begin
                        state <= S_B1;
                        scl_o <= 1'b0;
                        cnt   <= prer;
                    end
                    S_B1: if (cnt_done) begin
                        state <= S_B2;
                        sda_o <= bitval;
                        chk   <= chkval;
                        cnt   <= prer;
                    end
                    S_B2: if (cnt_done) begin
                        state <= S_B3;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                    S_B3: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_done) begin
                            state <= S_B4;
                            cnt   <= prer;
                            shreg <= {shreg[6:0], sda_i};
                            if (bitcnt == 4'd8 && cmd.wr) rxack <= sda_i;
                            if (bitcnt == 4'd7 && cmd.rd) rxr <= {shreg[6:0], sda_i};
                        end
                    end
                    S_B4: if (cnt_done) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        chk   <= 1'b0;
                        if (bitcnt == 4'd8) begin
                            state <= S_ENDL;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= S_B1;
                        end
                    end
                    S_ENDL: if (cnt_done) begin
                        if (cmd.sto) begin
                            state <= S_SP1;
                            sda_o <= 1'b0;
                            cnt   <= prer;
                        end else begin
                            state      <= S_HOLD;
                            cmd_active <= 1'b0;
                            tip        <= 1'b0;
                            iflag      <= 1'b1;
                        end
                    end
                    S_SP1: if (cnt_done) begin
                        state <= S_SP2;
                        scl_o <= 1'b1;
                        cnt   <= prer;
                    end
                    S_SP2: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt_done) begin
                            state <= S_SP3;
                            sda_o <= 1'b1;
                            cnt   <= prer;
                        end
                    end
                    S_SP3: if (cnt_done) begin
                        state      <= S_IDLE;
                        scl_o      <= 1'b1;
                        sda_o      <= 1'b1;
                        cmd_active <= 1'b0;
                        tip        <= 1'b0;
                        iflag      <= 1'b1;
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
