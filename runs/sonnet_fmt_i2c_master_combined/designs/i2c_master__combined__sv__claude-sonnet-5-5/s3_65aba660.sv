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
        S_IDLE,
        S_RS,
        S_STA,
        S_STB,
        S_L1,
        S_L2,
        S_H0,
        S_H1,
        S_H2,
        S_SPA,
        S_SP1,
        S_SP2W,
        S_SP2,
        S_SP3
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr;
    logic        rxack, busy, al, tip, ifl;
    logic        hold;
    logic        c_sta, c_sto, c_rd, c_wr, c_ack;
    logic [7:0]  txsh, rxsh;
    logic [3:0]  bitcnt;
    logic [16:0] cnt;
    logic        scl_r, sda_r;
    logic        sda_q, scl_q;

    logic [16:0] rl;
    logic        tick;
    logic        acc;
    logic        start_det, stop_det;
    logic        send1, lost1, lost2, lost;
    logic [7:0]  rdmux;

    assign rl   = {1'b0, prer} + 17'd1;
    assign tick = (cnt == 17'd0);
    assign acc  = cyc_i & stb_i & ~ack_o;

    assign start_det = scl_i & scl_q &  sda_q & ~sda_i;
    assign stop_det  = scl_i & scl_q & ~sda_q &  sda_i;

    assign scl_o = scl_r;
    assign sda_o = sda_r;

    always_comb begin
        case (adr_i)
            3'd0:    rdmux = prer[7:0];
            3'd1:    rdmux = prer[15:8];
            3'd2:    rdmux = {en, ien, 6'b0};
            3'd3:    rdmux = rxr;
            3'd4:    rdmux = {rxack, busy, al, 3'b000, tip, ifl};
            default: rdmux = 8'h00;
        endcase
    end

    logic in_h;
    always_comb begin
        in_h  = (state == S_H0) || (state == S_H1) || (state == S_H2);
        send1 = sda_r && ((c_wr && (bitcnt < 4'd8)) || (c_rd && (bitcnt == 4'd8)));
        lost1 = in_h && scl_i && send1 && ~sda_i;
        lost2 = in_h && stop_det;
        lost  = lost1 || lost2;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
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
            hold   <= 1'b0;
            c_sta  <= 1'b0;
            c_sto  <= 1'b0;
            c_rd   <= 1'b0;
            c_wr   <= 1'b0;
            c_ack  <= 1'b0;
            txsh   <= 8'h00;
            rxsh   <= 8'h00;
            bitcnt <= 4'd0;
            cnt    <= 17'd0;
            scl_r  <= 1'b1;
            sda_r  <= 1'b1;
            sda_q  <= 1'b1;
            scl_q  <= 1'b1;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o  <= acc;
            inta_o <= ifl & ien;
            sda_q  <= sda_i;
            scl_q  <= scl_i;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            en  <= dat_i[7];
                            ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) ifl <= 1'b0;
                            if (state == S_IDLE && en &&
                                (dat_i[6] | dat_i[5] | dat_i[4])) begin
                                c_sta  <= dat_i[7];
                                c_sto  <= dat_i[6];
                                c_rd   <= dat_i[5];
                                c_wr   <= dat_i[4];
                                c_ack  <= dat_i[3];
                                tip    <= dat_i[5] | dat_i[4];
                                if (dat_i[7]) al <= 1'b0;
                                txsh   <= txr;
                                bitcnt <= 4'd0;
                                cnt    <= rl;
                                if (dat_i[7]) begin
                                    if (hold) begin
                                        state <= S_RS;
                                        sda_r <= 1'b1;
                                    end else begin
                                        state <= S_STA;
                                        scl_r <= 1'b1;
                                        sda_r <= 1'b1;
                                    end
                                end else begin
                                    scl_r <= 1'b0;
                                    state <= (dat_i[5] | dat_i[4]) ? S_L1 : S_SPA;
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    dat_o <= rdmux;
                end
            end

            // core state machine
            case (state)
                S_IDLE: ;

                S_RS: begin
                    if (tick) begin
                        state <= S_STA;
                        scl_r <= 1'b1;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_STA: begin
                    if (scl_i && sda_i) begin
                        if (tick) begin
                            state <= S_STB;
                            sda_r <= 1'b0;
                            hold  <= 1'b1;
                            cnt   <= rl;
                        end else cnt <= cnt - 17'd1;
                    end else cnt <= rl;
                end

                S_STB: begin
                    if (tick) begin
                        scl_r <= 1'b0;
                        cnt   <= rl;
                        state <= (c_rd | c_wr) ? S_L1 : S_SPA;
                    end else cnt <= cnt - 17'd1;
                end

                S_L1: begin
                    if (tick) begin
                        state <= S_L2;
                        cnt   <= rl;
                        if (c_wr) sda_r <= (bitcnt < 4'd8) ? txsh[7] : 1'b1;
                        else      sda_r <= (bitcnt < 4'd8) ? 1'b1 : c_ack;
                    end else cnt <= cnt - 17'd1;
                end

                S_L2: begin
                    if (tick) begin
                        state <= S_H0;
                        scl_r <= 1'b1;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_H0: begin
                    if (scl_i) state <= S_H1;
                end

                S_H1: begin
                    if (tick) begin
                        if (c_wr && bitcnt == 4'd8) rxack <= sda_i;
                        if (c_rd && bitcnt < 4'd8)  rxsh  <= {rxsh[6:0], sda_i};
                        state <= S_H2;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_H2: begin
                    if (tick) begin
                        scl_r <= 1'b0;
                        cnt   <= rl;
                        if (bitcnt == 4'd8) begin
                            if (c_sto) state <= S_SPA;
                            else begin
                                state <= S_IDLE;
                                ifl   <= 1'b1;
                                tip   <= 1'b0;
                                if (c_rd) rxr <= rxsh;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            txsh   <= {txsh[6:0], 1'b0};
                            state  <= S_L1;
                        end
                    end else cnt <= cnt - 17'd1;
                end

                S_SPA: begin
                    if (tick) begin
                        state <= S_SP1;
                        sda_r <= 1'b0;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_SP1: begin
                    if (tick) begin
                        state <= S_SP2W;
                        scl_r <= 1'b1;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_SP2W: begin
                    if (scl_i) state <= S_SP2;
                end

                S_SP2: begin
                    if (tick) begin
                        state <= S_SP3;
                        sda_r <= 1'b1;
                        cnt   <= rl;
                    end else cnt <= cnt - 17'd1;
                end

                S_SP3: begin
                    if (tick) begin
                        state <= S_IDLE;
                        hold  <= 1'b0;
                        ifl   <= 1'b1;
                        tip   <= 1'b0;
                        if (c_rd) rxr <= rxsh;
                    end else cnt <= cnt - 17'd1;
                end

                default: state <= S_IDLE;
            endcase

            // arbitration lost: release lines, abandon command
            if (lost) begin
                scl_r <= 1'b1;
                sda_r <= 1'b1;
                state <= S_IDLE;
                hold  <= 1'b0;
                tip   <= 1'b0;
                al    <= 1'b1;
                ifl   <= 1'b1;
            end
        end
    end

endmodule
