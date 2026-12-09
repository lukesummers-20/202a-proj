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
        IDLE, RS0, RS1, ST1, S0, S1, S2, S3, SP0, SP1, SP2, SP3
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, ifl;
    logic        held;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic [3:0]  bitcnt;
    logic [7:0]  sh;
    logic [6:0]  rsh;
    logic [15:0] cnt;
    logic        prev_scl, prev_sda;

    logic acc;
    logic [7:0] rdata;
    logic wait_scl, tick;
    logic start_det, stop_det;
    logic next_sda, arb_bit, arb_lost, al_cond, in_sp;

    assign acc = cyc_i & stb_i & ~ack_o;

    always_comb begin
        case (adr_i)
            3'd0:    rdata = prer[7:0];
            3'd1:    rdata = prer[15:8];
            3'd2:    rdata = {en, ien, 6'b0};
            3'd3:    rdata = rxr;
            3'd4:    rdata = {rxack, busy, al, 3'b0, tip, ifl};
            default: rdata = 8'h00;
        endcase
    end

    assign inta_o = ifl & ien;

    assign wait_scl = (state == RS1) || (state == S2) || (state == SP2);
    assign tick     = (state != IDLE) && (cnt == 16'd0) && !(wait_scl && !scl_i);

    assign start_det = prev_scl & scl_i & prev_sda & ~sda_i;
    assign stop_det  = prev_scl & scl_i & ~prev_sda & sda_i;

    assign in_sp = (state == SP0) || (state == SP1) || (state == SP2) || (state == SP3);

    always_comb begin
        if (c_wr)
            next_sda = (bitcnt < 4'd8) ? sh[7] : 1'b1;
        else
            next_sda = (bitcnt < 4'd8) ? 1'b1 : c_ack;
        if (c_wr)
            arb_bit = (bitcnt < 4'd8);
        else
            arb_bit = (bitcnt == 4'd8) && c_ack;
        arb_lost = ((state == S2) || (state == S3)) && scl_i && sda_o && !sda_i && arb_bit;
        al_cond  = (state != IDLE) && ((stop_det && !in_sp) || arb_lost);
    end

    always_ff @(posedge clk) begin
        prev_scl <= scl_i;
        prev_sda <= sda_i;
        if (rst) begin
            prev_scl <= 1'b1;
            prev_sda <= 1'b1;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            prer     <= 16'hFFFF;
            en       <= 1'b0;
            ien      <= 1'b0;
            txr      <= 8'h00;
            rxr      <= 8'h00;
            rxack    <= 1'b0;
            busy     <= 1'b0;
            al       <= 1'b0;
            tip      <= 1'b0;
            ifl      <= 1'b0;
            held     <= 1'b0;
            c_sta    <= 1'b0;
            c_sto    <= 1'b0;
            c_rd     <= 1'b0;
            c_wr     <= 1'b0;
            c_ack    <= 1'b0;
            bitcnt   <= 4'd0;
            sh       <= 8'h00;
            rsh      <= 7'h00;
            cnt      <= 16'hFFFF;
            state    <= IDLE;
            scl_o    <= 1'b1;
            sda_o    <= 1'b1;
        end else begin
            ack_o <= acc;
            if (acc) dat_o <= rdata;

            // bus condition tracking
            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // prescale counter
            if (state == IDLE || (wait_scl && !scl_i) || cnt == 16'd0)
                cnt <= prer;
            else
                cnt <= cnt - 16'd1;

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) ifl <= 1'b0;
                        if (en && (dat_i[6] || dat_i[5] || dat_i[4]) && state == IDLE) begin
                            c_sta  <= dat_i[7];
                            c_sto  <= dat_i[6];
                            c_rd   <= dat_i[5];
                            c_wr   <= dat_i[4];
                            c_ack  <= dat_i[3];
                            bitcnt <= 4'd0;
                            sh     <= txr;
                            tip    <= dat_i[5] | dat_i[4];
                            if (dat_i[7]) al <= 1'b0;
                            if (dat_i[7]) begin
                                if (held) begin
                                    state <= RS0;
                                    sda_o <= 1'b1;
                                end else begin
                                    state <= RS1;
                                    scl_o <= 1'b1;
                                    sda_o <= 1'b1;
                                end
                            end else if (dat_i[5] || dat_i[4]) begin
                                state <= S0;
                                scl_o <= 1'b0;
                            end else begin
                                state <= SP0;
                                scl_o <= 1'b0;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            // state machine
            case (state)
                RS0: if (tick) begin
                    state <= RS1;
                    scl_o <= 1'b1;
                end
                RS1: if (tick) begin
                    state <= ST1;
                    sda_o <= 1'b0;
                end
                ST1: if (tick) begin
                    bitcnt <= 4'd0;
                    scl_o  <= 1'b0;
                    if (c_rd || c_wr) state <= S0;
                    else              state <= SP0;
                end
                S0: if (tick) begin
                    state <= S1;
                    sda_o <= next_sda;
                end
                S1: if (tick) begin
                    state <= S2;
                    scl_o <= 1'b1;
                end
                S2: if (tick) begin
                    state <= S3;
                    if (c_wr && bitcnt == 4'd8) rxack <= sda_i;
                    if (c_rd && bitcnt < 4'd8) begin
                        rsh <= {rsh[5:0], sda_i};
                        if (bitcnt == 4'd7) rxr <= {rsh, sda_i};
                    end
                end
                S3: if (tick) begin
                    scl_o <= 1'b0;
                    if (bitcnt == 4'd8) begin
                        if (c_sto) begin
                            state <= SP0;
                        end else begin
                            state <= IDLE;
                            held  <= 1'b1;
                            ifl   <= 1'b1;
                            tip   <= 1'b0;
                        end
                    end else begin
                        bitcnt <= bitcnt + 4'd1;
                        sh     <= {sh[6:0], 1'b0};
                        state  <= S0;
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
                    state <= IDLE;
                    held  <= 1'b0;
                    ifl   <= 1'b1;
                    tip   <= 1'b0;
                end
                default: ;
            endcase

            // arbitration lost overrides
            if (al_cond) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                state <= IDLE;
                held  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
