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
        S_IDLE, S_ST1, S_ST2, S_ST3, S_ST4,
        S_BA, S_BB, S_BC, S_BD,
        S_SP0, S_SP1, S_SP2, S_SP3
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
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic        rxack, busy, al, tip, iflag;
    logic        scl_prev, sda_prev;

    logic        wb_acc, wr_acc, cmd_go;
    logic        start_det, stop_det;
    logic        chk, al_det, cnt_zero;
    logic [7:0]  sr;
    logic [7:0]  rd_mux;

    always_comb begin
        wb_acc    = cyc_i & stb_i & ~ack_o;
        wr_acc    = wb_acc & we_i;
        cmd_go    = wr_acc & (adr_i == 3'd4) & ctr[7] & (dat_i[6] | dat_i[5] | dat_i[4]);
        start_det = scl_prev & scl_i & sda_prev & ~sda_i;
        stop_det  = scl_prev & scl_i & ~sda_prev & sda_i;
        cnt_zero  = (cnt == 16'd0);
        chk       = (cmd.wr & (bitcnt < 4'd8)) | (cmd.rd & (bitcnt == 4'd8));
        al_det    = (((state == S_BB) | (state == S_BC)) & chk & sda_o & scl_i & ~sda_i) |
                    (stop_det & (state inside {S_ST1, S_ST2, S_ST3, S_ST4,
                                               S_BA, S_BB, S_BC, S_BD}));
        sr        = {rxack, busy, al, 3'b000, tip, iflag};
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
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            inta_o   <= 1'b0;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
            state    <= S_IDLE;
            cmd      <= '0;
            prer     <= 16'hFFFF;
            ctr      <= 8'h00;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            shreg    <= 8'h00;
            cnt      <= 16'd0;
            bitcnt   <= 4'd0;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            iflag    <= 1'b0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
        end else begin
            ack_o    <= wb_acc;
            if (wb_acc & ~we_i) dat_o <= rd_mux;
            scl_prev <= scl_i;
            sda_prev <= sda_i;
            inta_o   <= iflag & ctr[6];

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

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

            case (state)
                S_IDLE: begin
                    if (cmd_go) begin
                        cmd.sta <= dat_i[7];
                        cmd.sto <= dat_i[6];
                        cmd.rd  <= dat_i[5];
                        cmd.wr  <= dat_i[4];
                        cmd.ack <= dat_i[3];
                        tip     <= dat_i[5] | dat_i[4];
                        if (dat_i[7]) al <= 1'b0;
                        shreg   <= txr;
                        bitcnt  <= 4'd0;
                        cnt     <= prer;
                        if (dat_i[7]) begin
                            state <= S_ST1;
                            sda_o <= 1'b1;
                        end else if (dat_i[5] | dat_i[4]) begin
                            state <= S_BA;
                            scl_o <= 1'b0;
                            sda_o <= dat_i[4] ? txr[7] : 1'b1;
                        end else begin
                            state <= S_SP0;
                            scl_o <= 1'b0;
                        end
                    end
                end
                S_ST1: begin
                    if (cnt_zero) begin
                        state <= S_ST2; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_ST2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_zero) begin
                        state <= S_ST3; sda_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_ST3: begin
                    if (cnt_zero) begin
                        state <= S_ST4; scl_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_ST4: begin
                    if (cnt_zero) begin
                        state  <= S_BA;
                        sda_o  <= cmd.wr ? shreg[7] : 1'b1;
                        bitcnt <= 4'd0;
                        cnt    <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_BA: begin
                    if (cnt_zero) begin
                        state <= S_BB; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_BB: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_zero) begin
                        state <= S_BC;
                        cnt   <= prer;
                        if (bitcnt < 4'd8) shreg <= {shreg[6:0], sda_i};
                        else if (cmd.wr)   rxack <= sda_i;
                    end else cnt <= cnt - 16'd1;
                end
                S_BC: begin
                    if (cnt_zero) begin
                        state <= S_BD; scl_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_BD: begin
                    if (cnt_zero) begin
                        cnt <= prer;
                        if (bitcnt == 4'd8) begin
                            if (cmd.sto) begin
                                state <= S_SP0;
                            end else begin
                                state <= S_IDLE;
                                iflag <= 1'b1;
                                tip   <= 1'b0;
                                if (cmd.rd) rxr <= shreg;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            state  <= S_BA;
                            if (bitcnt == 4'd7) sda_o <= cmd.wr ? 1'b1 : cmd.ack;
                            else                sda_o <= cmd.wr ? shreg[7] : 1'b1;
                        end
                    end else cnt <= cnt - 16'd1;
                end
                S_SP0: begin
                    if (cnt_zero) begin
                        state <= S_SP1; sda_o <= 1'b0; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP1: begin
                    if (cnt_zero) begin
                        state <= S_SP2; scl_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt_zero) begin
                        state <= S_SP3; sda_o <= 1'b1; cnt <= prer;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP3: begin
                    if (cnt_zero) begin
                        state <= S_IDLE;
                        iflag <= 1'b1;
                        tip   <= 1'b0;
                        if (cmd.rd) rxr <= shreg;
                    end else cnt <= cnt - 16'd1;
                end
                default: begin
                    state <= S_IDLE;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end
            endcase

            if (al_det) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
            end
        end
    end

endmodule
