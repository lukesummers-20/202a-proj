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
        IDLE   = 4'd0,
        S_R0   = 4'd1,   // repeated/fresh START: scl low, sda high
        S_R1   = 4'd2,   // scl released (wait for scl_i high), sda high
        S_R2   = 4'd3,   // scl high, sda low (START)
        S_R3   = 4'd4,   // scl low, sda low
        S_B0   = 4'd5,   // byte bit: scl low, sda = bit
        S_B1   = 4'd6,   // scl released (wait), sda = bit
        S_B2   = 4'd7,   // scl high, sample
        S_B3   = 4'd8,   // scl low
        S_T0   = 4'd9,   // STOP: scl low, sda low
        S_T1   = 4'd10,  // scl released (wait), sda low
        S_T2   = 4'd11,  // scl high, sda low
        S_T3   = 4'd12,  // scl high, sda high (STOP)
        S_LOST = 4'd13   // arbitration lost: release both lines
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        ctr_en, ctr_ien;
    logic [7:0]  txr, rxr, shreg;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        rxack, busy, al, tip, iflag;
    logic [3:0]  bitcnt;
    logic [15:0] cnt;
    logic        prev_scl, prev_sda, hold_scl, hold_sda;

    logic        acc, cmd_go, qdone, qwait, adv;
    logic        stop_det, arb_lost, lost_now, busy_state;
    logic        txbit;
    logic [7:0]  rdmux;

    assign acc        = cyc_i && stb_i && !ack_o;
    assign qdone      = (cnt == prer);
    assign qwait      = (state == S_R1) || (state == S_B1) || (state == S_T1);
    assign adv        = qdone && (!qwait || scl_i);
    assign cmd_go     = acc && we_i && (adr_i == 3'd4) && ctr_en &&
                        (dat_i[6] || dat_i[5] || dat_i[4]) && (state == IDLE);
    assign stop_det   = scl_i && prev_scl && !prev_sda && sda_i;
    assign busy_state = (state >= S_R0) && (state <= S_B3);

    assign txbit = (bitcnt < 4'd8) ? (c_wr ? txr[3'd7 - bitcnt[2:0]] : 1'b1)
                                   : (c_wr ? 1'b1 : c_ack);

    assign arb_lost = (state == S_B2) && adv &&
                      ((bitcnt < 4'd8) ? (c_wr && txr[3'd7 - bitcnt[2:0]] && !sda_i)
                                       : (c_rd && c_ack && !sda_i));

    assign lost_now = busy_state && (stop_det || arb_lost);

    assign inta_o = iflag && ctr_ien;

    // Pin drive: state-decoded; IDLE holds the last driven levels
    always_comb begin
        case (state)
            IDLE:    {scl_o, sda_o} = {hold_scl, hold_sda};
            S_R0:    {scl_o, sda_o} = 2'b01;
            S_R1:    {scl_o, sda_o} = 2'b11;
            S_R2:    {scl_o, sda_o} = 2'b10;
            S_R3:    {scl_o, sda_o} = 2'b00;
            S_B0:    {scl_o, sda_o} = {1'b0, txbit};
            S_B1:    {scl_o, sda_o} = {1'b1, txbit};
            S_B2:    {scl_o, sda_o} = {1'b1, txbit};
            S_B3:    {scl_o, sda_o} = {1'b0, txbit};
            S_T0:    {scl_o, sda_o} = 2'b00;
            S_T1:    {scl_o, sda_o} = 2'b10;
            S_T2:    {scl_o, sda_o} = 2'b10;
            S_T3:    {scl_o, sda_o} = 2'b11;
            default: {scl_o, sda_o} = 2'b11;  // S_LOST
        endcase
    end

    // Register read mux
    always_comb begin
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {ctr_en, ctr_ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, iflag};
            default: rdmux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            prer    <= 16'hFFFF;
            ctr_en  <= 1'b0;
            ctr_ien <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            c_sta   <= 1'b0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            iflag   <= 1'b0;
            bitcnt  <= 4'd0;
            cnt     <= 16'd0;
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            hold_scl <= 1'b1;
            hold_sda <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            ack_o    <= acc;
            prev_scl <= scl_i;
            prev_sda <= sda_i;
            hold_scl <= scl_o;
            hold_sda <= sda_o;

            // Bus activity monitor for BUSY
            if (scl_i && prev_scl) begin
                if (prev_sda && !sda_i)
                    busy <= 1'b1;
                else if (!prev_sda && sda_i)
                    busy <= 1'b0;
            end

            // Quarter-period timer
            if (state == IDLE || adv || (qwait && !scl_i))
                cnt <= 16'd0;
            else if (!qdone)
                cnt <= cnt + 16'd1;

            // Bus register access
            if (acc)
                dat_o <= rdmux;

            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin
                        ctr_en  <= dat_i[7];
                        ctr_ien <= dat_i[6];
                    end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0])
                            iflag <= 1'b0;
                    end
                    default: ;
                endcase
            end

            // Command sequencer
            if (lost_now) begin
                state <= S_LOST;
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
            end else begin
                case (state)
                    IDLE: begin
                        if (cmd_go) begin
                            c_sta  <= dat_i[7];
                            c_sto  <= dat_i[6];
                            c_rd   <= dat_i[5];
                            c_wr   <= dat_i[4];
                            c_ack  <= dat_i[3];
                            tip    <= dat_i[5] || dat_i[4];
                            if (dat_i[7])
                                al <= 1'b0;
                            bitcnt <= 4'd0;
                            if (dat_i[7])
                                state <= S_R0;
                            else if (dat_i[5] || dat_i[4])
                                state <= S_B0;
                            else
                                state <= S_T0;
                        end
                    end
                    S_LOST: begin
                        state <= IDLE;
                    end
                    default: begin
                        if (adv) begin
                            case (state)
                                S_R0: state <= S_R1;
                                S_R1: state <= S_R2;
                                S_R2: state <= S_R3;
                                S_R3: begin
                                    if (c_wr || c_rd) begin
                                        state  <= S_B0;
                                        bitcnt <= 4'd0;
                                    end else if (c_sto) begin
                                        state <= S_T0;
                                    end else begin
                                        state <= IDLE;
                                        iflag <= 1'b1;
                                        tip   <= 1'b0;
                                    end
                                end
                                S_B0: state <= S_B1;
                                S_B1: state <= S_B2;
                                S_B2: begin
                                    state <= S_B3;
                                    if (bitcnt < 4'd8) begin
                                        if (c_rd)
                                            shreg <= {shreg[6:0], sda_i};
                                    end else begin
                                        if (c_wr)
                                            rxack <= sda_i;
                                    end
                                end
                                S_B3: begin
                                    if (bitcnt < 4'd8) begin
                                        bitcnt <= bitcnt + 4'd1;
                                        state  <= S_B0;
                                    end else begin
                                        if (c_rd)
                                            rxr <= shreg;
                                        if (c_sto) begin
                                            state <= S_T0;
                                        end else begin
                                            state <= IDLE;
                                            iflag <= 1'b1;
                                            tip   <= 1'b0;
                                        end
                                    end
                                end
                                S_T0: state <= S_T1;
                                S_T1: state <= S_T2;
                                S_T2: state <= S_T3;
                                S_T3: begin
                                    state <= IDLE;
                                    iflag <= 1'b1;
                                    tip   <= 1'b0;
                                end
                                default: ;
                            endcase
                        end
                    end
                endcase
            end
        end
    end

endmodule
