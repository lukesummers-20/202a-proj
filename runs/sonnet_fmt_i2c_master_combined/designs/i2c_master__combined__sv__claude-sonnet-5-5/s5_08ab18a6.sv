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
        S_IDLE, S_RS1, S_RS2, S_ST,
        S_B0, S_B1, S_B2, S_B3,
        S_E0, S_SP1, S_SP2, S_SP3,
        S_DONE
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic        cmd_sto, cmd_rd, cmd_wr, cmd_ack;
    logic        rxack, busy, al, tip, ifl, hold;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        scl_q, sda_q;

    logic        access;
    logic        start_det, stop_det;
    logic        arb_en, arb_lost, stop_al, al_ev;
    logic [7:0]  rdata;

    assign access = cyc_i & stb_i & ~ack_o;
    assign inta_o = ifl & ien;

    assign start_det = scl_i & scl_q & ~sda_i & sda_q;
    assign stop_det  = scl_i & scl_q &  sda_i & ~sda_q;

    always_comb begin
        arb_en = 1'b0;
        if (state == S_B2 || state == S_B3) begin
            if (cmd_wr && bitcnt < 4'd8)
                arb_en = 1'b1;
            else if (cmd_rd && bitcnt == 4'd8 && cmd_ack)
                arb_en = 1'b1;
        end
        arb_lost = arb_en & sda_o & ~sda_i & scl_i;
        stop_al  = stop_det & (state == S_RS2 || state == S_B2 || state == S_B3);
        al_ev    = arb_lost | stop_al;
    end

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        scl_q <= scl_i;
        sda_q <= sda_i;
        if (rst) begin
            scl_q   <= 1'b1;
            sda_q   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            prer    <= 16'hFFFF;
            en      <= 1'b0;
            ien     <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            sh      <= 8'h00;
            cmd_sto <= 1'b0;
            cmd_rd  <= 1'b0;
            cmd_wr  <= 1'b0;
            cmd_ack <= 1'b0;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            hold    <= 1'b0;
            bitcnt  <= 4'd0;
            cnt     <= 16'd0;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            state   <= S_IDLE;
        end else begin
            ack_o <= access;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (access) begin
                if (!we_i) begin
                    dat_o <= rdata;
                end else begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (|dat_i[6:4]) begin
                                if (en && state == S_IDLE) begin
                                    if (dat_i[0]) ifl <= 1'b0;
                                    cmd_sto <= dat_i[6];
                                    cmd_rd  <= dat_i[5];
                                    cmd_wr  <= dat_i[4];
                                    cmd_ack <= dat_i[3];
                                    bitcnt  <= 4'd0;
                                    sh      <= txr;
                                    cnt     <= prer;
                                    if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                                    if (dat_i[7]) begin
                                        al    <= 1'b0;
                                        sda_o <= 1'b1;
                                        state <= S_RS1;
                                    end else if (dat_i[5] | dat_i[4]) begin
                                        scl_o <= 1'b0;
                                        state <= S_B0;
                                    end else if (hold) begin
                                        state <= S_E0;
                                    end else begin
                                        state <= S_DONE;
                                    end
                                end
                            end else if (dat_i[0]) begin
                                ifl <= 1'b0;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // protocol engine
            case (state)
                S_IDLE: ;
                S_RS1: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1; cnt <= prer; state <= S_RS2;
                    end else cnt <= cnt - 16'd1;
                end
                S_RS2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt == 16'd0) begin
                        sda_o <= 1'b0; cnt <= prer; state <= S_ST;
                    end else cnt <= cnt - 16'd1;
                end
                S_ST: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0; cnt <= prer; state <= S_B0;
                    end else cnt <= cnt - 16'd1;
                end
                S_B0: begin
                    if (cnt == 16'd0) begin
                        if (cmd_wr) sda_o <= (bitcnt == 4'd8) ? 1'b1 : sh[7];
                        else        sda_o <= (bitcnt == 4'd8) ? cmd_ack : 1'b1;
                        cnt <= prer; state <= S_B1;
                    end else cnt <= cnt - 16'd1;
                end
                S_B1: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1; cnt <= prer; state <= S_B2;
                    end else cnt <= cnt - 16'd1;
                end
                S_B2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt == 16'd0) begin
                        cnt <= prer; state <= S_B3;
                    end else cnt <= cnt - 16'd1;
                end
                S_B3: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        if (bitcnt == 4'd8) begin
                            if (cmd_wr) rxack <= sda_i;
                            if (cmd_rd) rxr   <= sh;
                            state <= cmd_sto ? S_E0 : S_DONE;
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            sh     <= {sh[6:0], cmd_rd ? sda_i : 1'b0};
                            state  <= S_B0;
                        end
                    end else cnt <= cnt - 16'd1;
                end
                S_E0: begin
                    if (cnt == 16'd0) begin
                        sda_o <= 1'b0; cnt <= prer; state <= S_SP1;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP1: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1; cnt <= prer; state <= S_SP2;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP2: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt == 16'd0) begin
                        sda_o <= 1'b1; cnt <= prer; state <= S_SP3;
                    end else cnt <= cnt - 16'd1;
                end
                S_SP3: begin
                    if (cnt == 16'd0) state <= S_DONE;
                    else cnt <= cnt - 16'd1;
                end
                S_DONE: begin
                    ifl   <= 1'b1;
                    tip   <= 1'b0;
                    hold  <= ~cmd_sto;
                    state <= S_IDLE;
                end
                default: state <= S_IDLE;
            endcase

            // arbitration lost overrides everything
            if (al_ev) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= S_IDLE;
                hold  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
