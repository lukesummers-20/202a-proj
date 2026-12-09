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
        S_IDLE, S_STPRE, S_RSA, S_RSB, S_STA, S_L1, S_L2, S_H1, S_H2,
        S_SPA, S_SPB, S_DONE
    } state_t;

    state_t state;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, sh;
    logic [15:0] cnt;
    logic [3:0]  bitn;
    logic        c_wr, c_rd, c_sto, c_ack;
    logic        if_q, tip, al, busy, rxack;
    logic        sda_q;

    logic acc, stop_det, start_det, cmd_active, arb_chk, lost, cmd_start, iack_wr;
    logic [7:0] sr;
    logic [7:0] rd_mux;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign stop_det  = scl_i & sda_i & ~sda_q;
    assign start_det = scl_i & ~sda_i & sda_q;
    assign sr        = {rxack, busy, al, 3'b000, tip, if_q};
    assign iack_wr   = acc & we_i & (adr_i == 3'd4) & dat_i[0];
    assign cmd_start = acc & we_i & (adr_i == 3'd4) & en & (state == S_IDLE) &
                       (dat_i[4] | dat_i[5] | dat_i[6]);

    always_comb begin
        cmd_active = (state == S_RSA) || (state == S_RSB) || (state == S_STA) ||
                     (state == S_L1)  || (state == S_L2)  || (state == S_H1)  ||
                     (state == S_H2)  || (state == S_SPA) || (state == S_SPB);
        arb_chk = ((state == S_H1) || (state == S_H2)) && sda_o && scl_i && !sda_i &&
                  ((c_wr && (bitn != 4'd8)) || (c_rd && (bitn == 4'd8)));
        lost = (cmd_active && stop_det) || arb_chk;
    end

    always_comb begin
        case (adr_i)
            3'd0:    rd_mux = prer[7:0];
            3'd1:    rd_mux = prer[15:8];
            3'd2:    rd_mux = {en, ien, 6'b000000};
            3'd3:    rd_mux = rxr;
            3'd4:    rd_mux = sr;
            default: rd_mux = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            prer   <= 16'hFFFF;
            en     <= 1'b0;
            ien    <= 1'b0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            sh     <= 8'h00;
            cnt    <= 16'h0000;
            bitn   <= 4'd0;
            c_wr   <= 1'b0;
            c_rd   <= 1'b0;
            c_sto  <= 1'b0;
            c_ack  <= 1'b0;
            if_q   <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            sda_q  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o  <= acc;
            sda_q  <= sda_i;
            inta_o <= if_q & ien;

            if (start_det)     busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // register bus
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin en <= dat_i[7]; ien <= dat_i[6]; end
                        3'd3: txr <= dat_i;
                        default: ;
                    endcase
                end else begin
                    dat_o <= rd_mux;
                end
            end

            // core state machine
            case (state)
                S_IDLE: begin
                    if (!en) cnt <= prer;
                    else if (!scl_o) begin
                        if (cnt != 16'd0) cnt <= cnt - 16'd1;
                    end else if (scl_i && sda_i) begin
                        if (cnt != 16'd0) cnt <= cnt - 16'd1;
                    end else cnt <= prer;

                    if (cmd_start) begin
                        c_wr  <= dat_i[4];
                        c_rd  <= dat_i[5];
                        c_sto <= dat_i[6];
                        c_ack <= dat_i[3];
                        bitn  <= 4'd0;
                        sh    <= txr;
                        tip   <= dat_i[4] | dat_i[5];
                        if (dat_i[7]) begin
                            al <= 1'b0;
                            if (!scl_o) begin
                                sda_o <= 1'b1;
                                cnt   <= prer;
                                state <= S_RSA;
                            end else begin
                                state <= S_STPRE;
                            end
                        end else begin
                            if (scl_o) begin
                                scl_o <= 1'b0;
                                cnt   <= prer;
                            end
                            state <= S_L1;
                        end
                    end
                end

                S_STPRE: begin
                    if (scl_i && sda_i) begin
                        if (cnt == 16'd0) begin
                            sda_o <= 1'b0;
                            cnt   <= prer;
                            state <= S_STA;
                        end else cnt <= cnt - 16'd1;
                    end else cnt <= prer;
                end

                S_RSA: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= S_RSB;
                    end else cnt <= cnt - 16'd1;
                end

                S_RSB: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt == 16'd0) begin
                        sda_o <= 1'b0;
                        cnt   <= prer;
                        state <= S_STA;
                    end else cnt <= cnt - 16'd1;
                end

                S_STA: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        state <= S_L1;
                    end else cnt <= cnt - 16'd1;
                end

                S_L1: begin
                    if (cnt == 16'd0) begin
                        cnt <= prer;
                        if ((bitn == 4'd9) || (!c_wr && !c_rd)) begin
                            sda_o <= 1'b0;
                            state <= S_SPA;
                        end else begin
                            state <= S_L2;
                            if (c_wr) begin
                                if (bitn < 4'd8) begin
                                    sda_o <= sh[7];
                                    sh    <= {sh[6:0], 1'b0};
                                end else begin
                                    sda_o <= 1'b1;
                                end
                            end else begin
                                if (bitn < 4'd8) sda_o <= 1'b1;
                                else             sda_o <= c_ack;
                            end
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
                        if (c_rd && (bitn < 4'd8)) sh <= {sh[6:0], sda_i};
                        if (c_wr && (bitn == 4'd8)) rxack <= sda_i;
                        cnt   <= prer;
                        state <= S_H2;
                    end else cnt <= cnt - 16'd1;
                end

                S_H2: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b0;
                        cnt   <= prer;
                        if (bitn == 4'd8) begin
                            bitn <= 4'd9;
                            if (c_sto) state <= S_L1;
                            else       state <= S_DONE;
                        end else begin
                            bitn  <= bitn + 4'd1;
                            state <= S_L1;
                        end
                    end else cnt <= cnt - 16'd1;
                end

                S_SPA: begin
                    if (cnt == 16'd0) begin
                        scl_o <= 1'b1;
                        cnt   <= prer;
                        state <= S_SPB;
                    end else cnt <= cnt - 16'd1;
                end

                S_SPB: begin
                    if (!scl_i) cnt <= prer;
                    else if (cnt == 16'd0) begin
                        sda_o <= 1'b1;
                        state <= S_DONE;
                    end else cnt <= cnt - 16'd1;
                end

                S_DONE: begin
                    tip <= 1'b0;
                    if (c_rd) rxr <= sh;
                    cnt   <= prer;
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase

            // arbitration loss overrides
            if (lost) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                al    <= 1'b1;
                tip   <= 1'b0;
                cnt   <= prer;
                state <= S_IDLE;
            end

            // interrupt flag
            if (lost || (state == S_DONE)) if_q <= 1'b1;
            else if (iack_wr)              if_q <= 1'b0;
        end
    end

endmodule
