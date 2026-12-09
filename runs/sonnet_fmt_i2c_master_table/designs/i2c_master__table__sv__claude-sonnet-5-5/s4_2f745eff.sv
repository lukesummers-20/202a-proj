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
        IDLE, RS0, ST0, ST1, LA, LB, LC, HI, SP0, SP1, SP2, SP3
    } state_t;

    state_t state;

    logic [15:0] prer, cnt;
    logic        en, ien;
    logic [7:0]  txr, rxr, shreg;
    logic        rxack, busy, al, tip, ifl;
    logic [3:0]  bitcnt;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic        holding;
    logic        sda_d, scl_d;

    logic        acc;
    logic        start_det, stop_det;
    logic        ok, tick;
    logic        chk, lost_chk, lost_stop, lost, in_stop;
    logic [7:0]  rdmux;
    logic        bit_val;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign start_det = scl_i & scl_d & sda_d & ~sda_i;
    assign stop_det  = scl_i & scl_d & ~sda_d & sda_i;

    always_comb begin
        ok = 1'b1;
        if (state == ST0)
            ok = scl_i & sda_i;
        else if (state == HI || state == SP2)
            ok = scl_i;
    end

    assign tick = ok & (cnt == 16'd0);

    assign in_stop = (state == SP0) || (state == SP1) || (state == SP2) || (state == SP3);
    assign chk = c_wr ? (bitcnt != 4'd8) : (bitcnt == 4'd8);
    assign lost_chk  = (state == HI) && scl_i && sda_o && !sda_i && chk;
    assign lost_stop = stop_det && (state != IDLE) && !in_stop &&
                       !((state == ST0) && !holding);
    assign lost = lost_chk | lost_stop;

    always_comb begin
        if (bitcnt == 4'd8)
            bit_val = c_wr ? 1'b1 : c_ack;
        else
            bit_val = c_wr ? shreg[7] : 1'b1;
    end

    always_comb begin
        case (adr_i)
            3'd0: rdmux = prer[7:0];
            3'd1: rdmux = prer[15:8];
            3'd2: rdmux = {en, ien, 6'b0};
            3'd3: rdmux = rxr;
            3'd4: rdmux = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdmux = 8'h00;
        endcase
    end

    always_comb begin
        inta_o = ifl & ien;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            cnt     <= 16'hFFFF;
            en      <= 1'b0;
            ien     <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            rxack   <= 1'b0;
            busy    <= 1'b0;
            al      <= 1'b0;
            tip     <= 1'b0;
            ifl     <= 1'b0;
            bitcnt  <= 4'd0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            holding <= 1'b0;
            sda_d   <= 1'b1;
            scl_d   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            scl_o   <= 1'b1;
            sda_o   <= 1'b1;
            state   <= IDLE;
        end else begin
            sda_d <= sda_i;
            scl_d <= scl_i;
            ack_o <= acc;
            if (acc)
                dat_o <= rdmux;

            cnt <= (!ok || cnt == 16'd0) ? prer : (cnt - 16'd1);

            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: if (dat_i[0]) ifl <= 1'b0;
                    default: ;
                endcase
            end

            // core state machine
            if (!en) begin
                state   <= IDLE;
                scl_o   <= 1'b1;
                sda_o   <= 1'b1;
                holding <= 1'b0;
            end else if (lost) begin
                state   <= IDLE;
                scl_o   <= 1'b1;
                sda_o   <= 1'b1;
                holding <= 1'b0;
                tip     <= 1'b0;
                al      <= 1'b1;
                ifl     <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        if (acc && we_i && (adr_i == 3'd4) &&
                            (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            c_sto  <= dat_i[6];
                            c_rd   <= dat_i[5];
                            c_wr   <= dat_i[4];
                            c_ack  <= dat_i[3];
                            shreg  <= txr;
                            bitcnt <= 4'd0;
                            cnt    <= prer;
                            if (dat_i[7])
                                al <= 1'b0;
                            if (dat_i[5] | dat_i[4]) begin
                                tip <= 1'b1;
                                if (dat_i[7]) begin
                                    if (holding) begin
                                        state <= RS0;
                                        sda_o <= 1'b1;
                                    end else begin
                                        state <= ST0;
                                        scl_o <= 1'b1;
                                        sda_o <= 1'b1;
                                    end
                                end else begin
                                    state <= LA;
                                    scl_o <= 1'b0;
                                end
                            end else begin
                                state <= SP0;
                                scl_o <= 1'b0;
                            end
                        end
                    end

                    RS0: if (tick) begin
                        state <= ST0;
                        scl_o <= 1'b1;
                    end

                    ST0: if (tick) begin
                        state <= ST1;
                        sda_o <= 1'b0;
                    end

                    ST1: if (tick) begin
                        state   <= LA;
                        scl_o   <= 1'b0;
                        holding <= 1'b1;
                    end

                    LA: if (tick) begin
                        state <= LB;
                        sda_o <= bit_val;
                    end

                    LB: if (tick) begin
                        state <= LC;
                    end

                    LC: if (tick) begin
                        state <= HI;
                        scl_o <= 1'b1;
                    end

                    HI: if (tick) begin
                        scl_o <= 1'b0;
                        if (bitcnt == 4'd8) begin
                            if (c_wr) rxack <= sda_i;
                            if (c_rd) rxr   <= shreg;
                            if (c_sto) begin
                                state <= SP0;
                            end else begin
                                state <= IDLE;
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                            end
                        end else begin
                            shreg  <= c_wr ? {shreg[6:0], 1'b0} : {shreg[6:0], sda_i};
                            bitcnt <= bitcnt + 4'd1;
                            state  <= LA;
                        end
                    end

                    SP0: if (tick) begin
                        state <= SP1;
                        sda_o <= 1'b0;
                    end

                    SP1: if (tick) begin
                        state <= SP2;
                        scl_o <= 1'b1;
                    end

                    SP2: if (tick) begin
                        state <= SP3;
                        sda_o <= 1'b1;
                    end

                    SP3: if (tick) begin
                        state   <= IDLE;
                        ifl     <= 1'b1;
                        tip     <= 1'b0;
                        holding <= 1'b0;
                    end

                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule
