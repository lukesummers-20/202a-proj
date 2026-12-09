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

    typedef enum logic [1:0] {Q0, Q1, Q2, Q3} qph_t;
    typedef enum logic [2:0] {S_IDLE, S_START, S_BYTE, S_ACKB, S_STOP} st_t;

    logic [15:0] prer;
    logic        en, ien;
    logic [7:0]  txr, rxr, tsh;
    logic        rxack, busy, al, tip, ifl;
    logic        c_sto, c_rd, c_wr, c_ack;
    st_t         st;
    qph_t        q;
    logic [15:0] cnt;
    logic [2:0]  bcnt;
    logic        sda_q, scl_q;

    logic        adv;
    logic        sda_val;
    logic [7:0]  rd_val;
    logic        stop_det, arb_stop, arb_sda, lost;
    logic        bus_start, bus_stop;

    // Phase advance: a quarter ends after P cycles; in Q2 the count only runs while scl_i is high
    always_comb begin
        if (q == Q2) adv = scl_i && (cnt == prer);
        else         adv = (cnt == prer);
    end

    // Data value driven during Q1 of each cell
    always_comb begin
        case (st)
            S_START: sda_val = 1'b1;
            S_BYTE:  sda_val = c_wr ? tsh[7] : 1'b1;
            S_ACKB:  sda_val = c_rd ? c_ack : 1'b1;
            default: sda_val = 1'b0;
        endcase
    end

    // Register read mux
    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = {en, ien, 6'b0};
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, ifl};
            default: rd_val = 8'h00;
        endcase
    end

    // Bus event detection and arbitration
    always_comb begin
        stop_det  = scl_q && scl_i && !sda_q && sda_i;
        bus_start = scl_q && scl_i && sda_q && !sda_i;
        bus_stop  = stop_det;
        arb_stop  = stop_det && (st != S_IDLE) && (st != S_STOP);
        arb_sda   = (q == Q2) && adv && sda_o && !sda_i &&
                    (((st == S_BYTE) && c_wr) || ((st == S_ACKB) && c_rd));
        lost      = arb_stop || arb_sda;
    end

    // Interrupt output
    always_comb begin
        inta_o = ifl & ien;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            prer  <= 16'hFFFF;
            en    <= 1'b0;
            ien   <= 1'b0;
            txr   <= 8'h00;
            rxr   <= 8'h00;
            tsh   <= 8'h00;
            rxack <= 1'b0;
            busy  <= 1'b0;
            al    <= 1'b0;
            tip   <= 1'b0;
            ifl   <= 1'b0;
            c_sto <= 1'b0;
            c_rd  <= 1'b0;
            c_wr  <= 1'b0;
            c_ack <= 1'b0;
            st    <= S_IDLE;
            q     <= Q0;
            cnt   <= 16'd0;
            bcnt  <= 3'd0;
            sda_q <= 1'b1;
            scl_q <= 1'b1;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            scl_o <= 1'b1;
            sda_o <= 1'b1;
        end else begin
            sda_q <= sda_i;
            scl_q <= scl_i;
            ack_o <= 1'b0;

            // Host register access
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
                            if (dat_i[0]) ifl <= 1'b0;
                            if (en && (dat_i[6] || dat_i[5] || dat_i[4])) begin
                                c_sto <= dat_i[6];
                                c_rd  <= dat_i[5];
                                c_wr  <= dat_i[4];
                                c_ack <= dat_i[3];
                                tip   <= 1'b1;
                                tsh   <= txr;
                                bcnt  <= 3'd0;
                                cnt   <= 16'd0;
                                q     <= Q0;
                                if (dat_i[7]) al <= 1'b0;
                                if (dat_i[7])                 st <= S_START;
                                else if (dat_i[5] || dat_i[4]) st <= S_BYTE;
                                else                          st <= S_STOP;
                            end
                        end
                        default: ;
                    endcase
                end
            end

            // Bit-level engine (only when a command is in progress)
            if (st != S_IDLE) begin
                if (lost) begin
                    al    <= 1'b1;
                    ifl   <= 1'b1;
                    tip   <= 1'b0;
                    st    <= S_IDLE;
                    scl_o <= 1'b1;
                    sda_o <= 1'b1;
                end else begin
                    // Quarter / cell sequencing
                    if (adv) begin
                        cnt <= 16'd0;
                        case (q)
                            Q0: q <= Q1;
                            Q1: q <= Q2;
                            Q2: begin
                                q <= Q3;
                                if (st == S_BYTE && c_rd) rxr <= {rxr[6:0], sda_i};
                                if (st == S_ACKB && c_wr) rxack <= sda_i;
                            end
                            Q3: begin
                                q <= Q0;
                                case (st)
                                    S_START: st <= (c_wr || c_rd) ? S_BYTE : S_STOP;
                                    S_BYTE: begin
                                        tsh <= {tsh[6:0], 1'b0};
                                        if (bcnt == 3'd7) st <= S_ACKB;
                                        else              bcnt <= bcnt + 3'd1;
                                    end
                                    S_ACKB: begin
                                        if (c_sto) st <= S_STOP;
                                        else begin
                                            st  <= S_IDLE;
                                            tip <= 1'b0;
                                            ifl <= 1'b1;
                                        end
                                    end
                                    S_STOP: begin
                                        st  <= S_IDLE;
                                        tip <= 1'b0;
                                        ifl <= 1'b1;
                                    end
                                    default: ;
                                endcase
                            end
                        endcase
                    end else if (q == Q2 && !scl_i) begin
                        cnt <= 16'd0;
                    end else begin
                        cnt <= cnt + 16'd1;
                    end

                    // SDA driving
                    if (q == Q1)
                        sda_o <= sda_val;
                    else if (q == Q3 && st == S_START)
                        sda_o <= 1'b0;
                    else if (q == Q3 && st == S_STOP)
                        sda_o <= 1'b1;

                    // SCL driving
                    if (q == Q0 && st != S_START)
                        scl_o <= 1'b0;
                    else if (q == Q2)
                        scl_o <= 1'b1;
                    else if (q == Q3 && adv && st != S_STOP)
                        scl_o <= 1'b0;
                end
            end

            // Bus busy tracking
            if (bus_start)     busy <= 1'b1;
            else if (bus_stop) busy <= 1'b0;
        end
    end

endmodule
