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

    typedef enum logic [1:0] {
        S_IDLE  = 2'd0,
        S_START = 2'd1,
        S_BIT   = 2'd2,
        S_STOP  = 2'd3
    } state_t;

    state_t      state;
    logic [1:0]  ph;          // phase within an operation (0..3)
    logic [3:0]  bitc;        // 0..7 data bits, 8 = ack slot
    logic [15:0] prer;
    logic [15:0] cnt;
    logic        tick;
    logic [7:0]  txr;
    logic [7:0]  rxr;
    logic [7:0]  tx_sh;
    logic        en, ien, iflag, al, busy, tip, rxack, held;
    logic        c_sto, c_rd, c_wr, c_ack;
    logic        scl_prev, sda_prev;
    logic        stop_evt, arb_sda, lost;
    logic        bit_val, scl_n, sda_n;
    logic [7:0]  rd_val;

    // ---------------- bit timing tick ----------------
    assign tick = (cnt == prer);

    always_ff @(posedge clk) begin
        if (rst)
            cnt <= 16'd0;
        else if (tick || (cnt > prer) || (cyc_i && stb_i && !ack_o && we_i && adr_i == 3'd4 && state == S_IDLE) || (state != S_IDLE && ph == 2'd1 && !scl_i))
            cnt <= 16'd0;
        else
            cnt <= cnt + 16'd1;
    end

    // ---------------- bus monitoring ----------------
    always_comb begin
        stop_evt = scl_i & scl_prev & ~sda_prev & sda_i;
    end

    // ---------------- arbitration ----------------
    always_comb begin
        arb_sda = (state == S_BIT) && (ph == 2'd2) && tick && ~sda_i &&
                  ((c_wr && (bitc < 4'd8) && tx_sh[7]) ||
                   (c_rd && (bitc == 4'd8) && c_ack));
        lost = (state != S_IDLE) && (state != S_STOP) && (stop_evt || arb_sda);
    end

    // ---------------- data bit value ----------------
    always_comb begin
        if (c_wr)
            bit_val = (bitc < 4'd8) ? tx_sh[7] : 1'b1;
        else
            bit_val = (bitc == 4'd8) ? c_ack : 1'b1;
    end

    // ---------------- line outputs ----------------
    always_comb begin
        scl_n = 1'b1;
        sda_n = 1'b1;
        case (state)
            S_IDLE: begin
                scl_n = ~held;
                sda_n = 1'b1;
            end
            S_START: begin
                case (ph)
                    2'd0: begin scl_n = 1'b0; sda_n = 1'b1; end
                    2'd1: begin scl_n = 1'b1; sda_n = 1'b1; end
                    2'd2: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b0; sda_n = 1'b0; end
                endcase
            end
            S_BIT: begin
                case (ph)
                    2'd0: begin scl_n = 1'b0; sda_n = bit_val; end
                    2'd1: begin scl_n = 1'b1; sda_n = bit_val; end
                    2'd2: begin scl_n = 1'b1; sda_n = bit_val; end
                    default: begin scl_n = 1'b0; sda_n = bit_val; end
                endcase
            end
            S_STOP: begin
                case (ph)
                    2'd0: begin scl_n = 1'b0; sda_n = 1'b0; end
                    2'd1: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b1; sda_n = 1'b1; end
                endcase
            end
            default: begin
                scl_n = 1'b1;
                sda_n = 1'b1;
            end
        endcase
    end

    assign scl_o  = scl_n;
    assign sda_o  = sda_n;
    assign inta_o = iflag & ien;

    // ---------------- read mux ----------------
    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en, ien, 6'b0};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_val = 8'h00;
        endcase
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            en      <= 1'b0;
            ien     <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            tx_sh   <= 8'h00;
            tip     <= 1'b0;
            iflag   <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            held    <= 1'b0;
            state   <= S_IDLE;
            ph      <= 2'd0;
            bitc    <= 4'd0;
            c_sto   <= 1'b0;
            c_rd    <= 1'b0;
            c_wr    <= 1'b0;
            c_ack   <= 1'b0;
            scl_prev <= 1'b1;
            sda_prev <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            ack_o    <= 1'b0;
            scl_prev <= scl_i;
            sda_prev <= sda_i;

            // bus START / STOP monitoring for BUSY
            if (scl_i && scl_prev && sda_prev && !sda_i)
                busy <= 1'b1;
            else if (stop_evt)
                busy <= 1'b0;

            // register access
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                dat_o <= rd_val;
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
                            if (dat_i[0])
                                iflag <= 1'b0;
                            if (en && (state == S_IDLE) && (dat_i[5] | dat_i[4] | dat_i[6])) begin
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                tip   <= 1'b1;
                                bitc  <= 4'd0;
                                tx_sh <= txr;
                                if (dat_i[7]) begin
                                    state <= S_START;
                                    ph    <= held ? 2'd0 : 2'd1;
                                    al    <= 1'b0;
                                end else if (dat_i[5] | dat_i[4]) begin
                                    state <= S_BIT;
                                    ph    <= 2'd0;
                                end else begin
                                    state <= S_STOP;
                                    ph    <= 2'd0;
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // arbitration loss or command sequencing
            if (lost) begin
                al    <= 1'b1;
                tip   <= 1'b0;
                iflag <= 1'b1;
                state <= S_IDLE;
                held  <= 1'b0;
                ph    <= 2'd0;
                bitc  <= 4'd0;
            end else if (tick) begin
                case (state)
                    S_START: begin
                        case (ph)
                            2'd0: ph <= 2'd1;
                            2'd1: if (scl_i) ph <= 2'd2;
                            2'd2: ph <= 2'd3;
                            default: begin
                                held  <= 1'b1;
                                state <= S_BIT;
                                ph    <= 2'd0;
                                bitc  <= 4'd0;
                            end
                        endcase
                    end

                    S_BIT: begin
                        case (ph)
                            2'd0: ph <= 2'd1;
                            2'd1: if (scl_i) ph <= 2'd2;
                            2'd2: begin
                                ph <= 2'd3;
                                if (c_wr && (bitc == 4'd8))
                                    rxack <= sda_i;
                                if (c_rd && (bitc < 4'd8))
                                    rxr <= {rxr[6:0], sda_i};
                            end
                            default: begin
                                ph <= 2'd0;
                                if (bitc < 4'd8) begin
                                    bitc  <= bitc + 4'd1;
                                    tx_sh <= {tx_sh[6:0], 1'b0};
                                end else begin
                                    bitc <= 4'd0;
                                    if (c_sto) begin
                                        state <= S_STOP;
                                    end else begin
                                        state <= S_IDLE;
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                    end
                                end
                            end
                        endcase
                    end

                    S_STOP: begin
                        case (ph)
                            2'd0: ph <= 2'd1;
                            2'd1: if (scl_i) ph <= 2'd2;
                            default: begin
                                ph    <= 2'd0;
                                state <= S_IDLE;
                                held  <= 1'b0;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                            end
                        endcase
                    end

                    default: ;
                endcase
            end
        end
    end

endmodule
