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

    typedef enum logic [2:0] {
        S_IDLE,   // bus released, no command
        S_HOLD,   // core holds bus, clock line low, waiting for next command
        S_STA_I,  // START generated from released bus
        S_STA_R,  // (repeated) START generated while holding the bus
        S_BYTE,   // byte transfer: 8 data bits + ninth (ACK) bit
        S_STO     // STOP condition
    } op_t;

    op_t        op;
    logic [15:0] prer;
    logic       ctr_en, ctr_ien;
    logic [7:0] txr, rxr, shreg;
    logic       c_sta, c_wr, c_rd, c_sto, c_ack;
    logic       iflag, tip, al, busy, rxack;
    logic       hold;
    logic [1:0] q;
    logic [15:0] pc;
    logic [3:0] bitcnt;
    logic       rbit;
    logic       scl_d, sda_d;
    logic       scl_n, sda_n;
    logic [7:0] rd_data;
    logic       stall, arb_data, arb_stop, arb, start_det, stop_det;

    // ---------------- combinational output / quarter decoding ----------------
    always_comb begin
        scl_n = 1'b1;
        sda_n = 1'b1;
        case (op)
            S_HOLD: begin
                scl_n = 1'b0;
                sda_n = c_wr | c_ack;
            end
            S_STA_I: begin
                case (q)
                    2'd0: begin scl_n = 1'b1; sda_n = 1'b1; end
                    2'd1: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b0; sda_n = 1'b0; end
                endcase
            end
            S_STA_R: begin
                case (q)
                    2'd0: begin scl_n = 1'b0; sda_n = 1'b1; end
                    2'd1: begin scl_n = 1'b1; sda_n = 1'b1; end
                    2'd2: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b0; sda_n = 1'b0; end
                endcase
            end
            S_STO: begin
                case (q)
                    2'd0: begin scl_n = 1'b0; sda_n = 1'b0; end
                    2'd1: begin scl_n = 1'b1; sda_n = 1'b0; end
                    default: begin scl_n = 1'b1; sda_n = 1'b1; end
                endcase
            end
            S_BYTE: begin
                scl_n = (q == 2'd2);
                if (bitcnt == 4'd8)
                    sda_n = c_wr | c_ack;
                else
                    sda_n = c_wr ? shreg[7] : 1'b1;
            end
            default: begin
                scl_n = 1'b1;
                sda_n = 1'b1;
            end
        endcase
    end

    assign scl_o = scl_n;
    assign sda_o = sda_n;

    always_comb begin
        stall     = scl_n & ~scl_i;
        arb_data  = (op == S_BYTE) && (q == 2'd2) && scl_i && ~sda_i &&
                    ((c_wr && (bitcnt != 4'd8) && shreg[7]) ||
                     (c_rd && (bitcnt == 4'd8) && c_ack));
        start_det = scl_i & scl_d & sda_d & ~sda_i;
        stop_det  = scl_i & scl_d & ~sda_d & sda_i;
        arb_stop  = stop_det & tip & (op != S_STO);
        arb       = tip & (arb_data | arb_stop);
    end

    always_comb begin
        case (adr_i)
            3'd0: rd_data = prer[7:0];
            3'd1: rd_data = prer[15:8];
            3'd2: rd_data = {ctr_en, ctr_ien, 6'b000000};
            3'd3: rd_data = rxr;
            3'd4: rd_data = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_data = 8'h00;
        endcase
    end

    always_comb begin
        inta_o = ctr_ien & iflag;
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            prer    <= 16'hFFFF;
            ctr_en  <= 1'b0;
            ctr_ien <= 1'b0;
            txr     <= 8'h00;
            rxr     <= 8'h00;
            shreg   <= 8'h00;
            c_sta   <= 1'b0;
            c_wr    <= 1'b0;
            c_rd    <= 1'b0;
            c_sto   <= 1'b0;
            c_ack   <= 1'b0;
            iflag   <= 1'b0;
            tip     <= 1'b0;
            al      <= 1'b0;
            busy    <= 1'b0;
            rxack   <= 1'b0;
            hold    <= 1'b0;
            op      <= S_IDLE;
            q       <= 2'd0;
            pc      <= 16'd0;
            bitcnt  <= 4'd0;
            rbit    <= 1'b1;
            scl_d   <= 1'b1;
            sda_d   <= 1'b1;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
        end else begin
            scl_d <= scl_i;
            sda_d <= sda_i;
            ack_o <= 1'b0;

            // ---------- bus access ----------
            if (cyc_i && stb_i && !ack_o) begin
                ack_o <= 1'b1;
                if (we_i) begin
                    case (adr_i)
                        3'd0: prer[7:0]  <= dat_i;
                        3'd1: prer[15:8] <= dat_i;
                        3'd2: begin
                            ctr_en  <= dat_i[7];
                            ctr_ien <= dat_i[6];
                        end
                        3'd3: txr <= dat_i;
                        3'd4: begin
                            if (dat_i[0]) iflag <= 1'b0;
                            if (ctr_en && (dat_i[7] | dat_i[6] | dat_i[5] | dat_i[4])) begin
                                c_sta <= dat_i[7];
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                tip   <= 1'b1;
                                q     <= 2'd0;
                                pc    <= 16'd0;
                                bitcnt <= 4'd0;
                                if (dat_i[7]) begin
                                    al <= 1'b0;
                                    op <= hold ? S_STA_R : S_STA_I;
                                end else if (dat_i[5] | dat_i[4]) begin
                                    op    <= S_BYTE;
                                    shreg <= txr;
                                end else begin
                                    op <= S_STO;
                                end
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    dat_o <= rd_data;
                end
            end

            // ---------- bus status ----------
            if (start_det) busy <= 1'b1;
            else if (stop_det) busy <= 1'b0;

            // ---------- command engine (overrides bus access on conflict) ----------
            if (arb) begin
                al    <= 1'b1;
                iflag <= 1'b1;
                tip   <= 1'b0;
                op    <= S_IDLE;
                hold  <= 1'b0;
                q     <= 2'd0;
                pc    <= 16'd0;
            end else if (op == S_STA_I || op == S_STA_R || op == S_BYTE || op == S_STO) begin
                if (stall) begin
                    pc <= 16'd0;
                end else if (pc == prer) begin
                    pc <= 16'd0;
                    case (op)
                        S_STA_I, S_STA_R: begin
                            if (q == 2'd3) begin
                                q     <= 2'd0;
                                op    <= S_BYTE;
                                bitcnt <= 4'd0;
                                shreg <= txr;
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_STO: begin
                            if (q == 2'd2) begin
                                op    <= S_IDLE;
                                hold  <= 1'b0;
                                tip   <= 1'b0;
                                iflag <= 1'b1;
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        S_BYTE: begin
                            if (q == 2'd2) begin
                                rbit <= sda_i;
                                if ((bitcnt == 4'd8) && c_wr) rxack <= sda_i;
                                q <= 2'd3;
                            end else if (q == 2'd3) begin
                                q     <= 2'd0;
                                shreg <= {shreg[6:0], rbit};
                                if (bitcnt == 4'd8) begin
                                    if (c_rd) rxr <= shreg;
                                    if (c_sto) begin
                                        op <= S_STO;
                                    end else begin
                                        op    <= S_HOLD;
                                        hold  <= 1'b1;
                                        tip   <= 1'b0;
                                        iflag <= 1'b1;
                                    end
                                end else begin
                                    bitcnt <= bitcnt + 4'd1;
                                end
                            end else begin
                                q <= q + 2'd1;
                            end
                        end
                        default: ;
                    endcase
                end else begin
                    pc <= pc + 16'd1;
                end
            end else begin
                pc <= 16'd0;
                q  <= 2'd0;
            end
        end
    end

endmodule
