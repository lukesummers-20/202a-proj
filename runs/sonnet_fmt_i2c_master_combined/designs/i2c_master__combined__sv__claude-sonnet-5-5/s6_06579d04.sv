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
        S_IDLE, S_SA0, S_SA1, S_SA3, S_SA4,
        S_L1, S_L2, S_H1, S_H2,
        S_SP0, S_SP1, S_SP2
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, ifl;
    logic [15:0] cnt;
    logic [3:0]  bitcnt;
    logic [7:0]  shreg;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic        scl_q, sda_q;

    logic        acc, cr_wr;
    logic        start_det, stop_det;
    logic        sda_bit, arb_en, lost1, lost2;
    logic [7:0]  rdmux;

    assign acc   = cyc_i & stb_i & ~ack_o;
    assign cr_wr = acc & we_i & (adr_i == 3'd4);

    assign start_det = scl_i & scl_q & sda_q & ~sda_i;
    assign stop_det  = scl_i & scl_q & ~sda_q & sda_i;

    always_comb begin
        inta_o = ifl & ien;
    end

    always_comb begin
        case (adr_i)
            3'd0: rdmux = prer[7:0];
            3'd1: rdmux = prer[15:8];
            3'd2: rdmux = {en, ien, 6'b000000};
            3'd3: rdmux = rxr;
            3'd4: rdmux = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdmux = 8'h00;
        endcase
    end

    always_comb begin
        if (c_wr)
            sda_bit = (bitcnt < 4'd8) ? shreg[7] : 1'b1;
        else if (c_rd)
            sda_bit = (bitcnt == 4'd8) ? c_ack : 1'b1;
        else
            sda_bit = 1'b1;
    end

    always_comb begin
        arb_en = (c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8) && c_ack);
        lost1  = ((state == S_H1) || (state == S_H2)) && arb_en && scl_i && ~sda_i && sda_o;
        lost2  = stop_det && (state != S_IDLE) && (state != S_SP1) && (state != S_SP2);
    end

    always_ff @(posedge clk) begin
        scl_q <= scl_i;
        sda_q <= sda_i;
        if (rst) begin
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            prer   <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            rxack  <= 1'b0;
            busy   <= 1'b0;
            al     <= 1'b0;
            tip    <= 1'b0;
            ifl    <= 1'b0;
            cnt    <= 16'h0000;
            bitcnt <= 4'd0;
            shreg  <= 8'h00;
            c_sta  <= 1'b0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            state  <= S_IDLE;
        end else begin
            ack_o <= acc;

            // register bus
            if (acc) begin
                dat_o <= rdmux;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        default: ;
                    endcase
                end
            end

            if (cr_wr && dat_i[0])
                ifl <= 1'b0;

            // bus monitor
            if (start_det)
                busy <= 1'b1;
            else if (stop_det)
                busy <= 1'b0;

            // core
            if (!en) begin
                state <= S_IDLE;
                scl_o <= 1'b1;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (cr_wr && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            c_sta  <= dat_i[7];
                            c_sto  <= dat_i[6];
                            c_rd   <= dat_i[5];
                            c_wr   <= dat_i[4];
                            c_ack  <= dat_i[3];
                            shreg  <= txr;
                            bitcnt <= 4'd0;
                            cnt    <= prer;
                            tip    <= dat_i[5] | dat_i[4];
                            if (dat_i[7]) begin
                                al    <= 1'b0;
                                sda_o <= 1'b1;
                                state <= S_SA0;
                            end else if (dat_i[5] | dat_i[4]) begin
                                sda_o <= dat_i[4] ? txr[7] : 1'b1;
                                state <= S_L2;
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_SP0;
                            end
                        end
                    end

                    S_SA0: begin
                        if (cnt == 16'd0) begin
                            scl_o <= 1'b1;
                            cnt   <= prer;
                            state <= S_SA1;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SA1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            sda_o <= 1'b0;
                            cnt   <= prer;
                            state <= S_SA3;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SA3: begin
                        if (cnt == 16'd0) begin
                            scl_o <= 1'b0;
                            cnt   <= prer;
                            state <= S_SA4;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SA4: begin
                        if (cnt == 16'd0) begin
                            sda_o <= sda_bit;
                            cnt   <= prer;
                            state <= S_L2;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L1: begin
                        if (cnt == 16'd0) begin
                            cnt <= prer;
                            if (bitcnt == 4'd9) begin
                                sda_o <= 1'b0;
                                state <= S_SP0;
                            end else begin
                                sda_o <= sda_bit;
                                state <= S_L2;
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_L2: begin
                        if (cnt == 16'd0) begin
                            scl_o <= 1'b1;
                            cnt   <= prer;
                            state <= S_H1;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_H1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            if (bitcnt < 4'd8)
                                shreg <= {shreg[6:0], c_wr ? 1'b0 : sda_i};
                            else if (c_wr)
                                rxack <= sda_i;
                            cnt   <= prer;
                            state <= S_H2;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_H2: begin
                        if (cnt == 16'd0) begin
                            scl_o  <= 1'b0;
                            bitcnt <= bitcnt + 4'd1;
                            cnt    <= prer;
                            if (bitcnt == 4'd8 && !c_sto) begin
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                                state <= S_IDLE;
                                if (c_rd) rxr <= shreg;
                            end else begin
                                state <= S_L1;
                            end
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SP0: begin
                        if (cnt == 16'd0) begin
                            scl_o <= 1'b1;
                            cnt   <= prer;
                            state <= S_SP1;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SP1: begin
                        if (!scl_i) cnt <= prer;
                        else if (cnt == 16'd0) begin
                            sda_o <= 1'b1;
                            cnt   <= prer;
                            state <= S_SP2;
                        end else cnt <= cnt - 16'd1;
                    end

                    S_SP2: begin
                        if (cnt == 16'd0) begin
                            ifl   <= 1'b1;
                            tip   <= 1'b0;
                            state <= S_IDLE;
                            if (c_rd) rxr <= shreg;
                        end else cnt <= cnt - 16'd1;
                    end

                    default: state <= S_IDLE;
                endcase

                // arbitration lost overrides everything
                if (lost1 || lost2) begin
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                    state <= S_IDLE;
                    tip   <= 1'b0;
                    al    <= 1'b1;
                    ifl   <= 1'b1;
                end
            end
        end
    end

endmodule
