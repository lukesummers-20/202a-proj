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
        ST_IDLE  = 3'd0,
        ST_HOLD  = 3'd1,
        ST_START = 3'd2,
        ST_BIT   = 3'd3,
        ST_STOP  = 3'd4
    } st_t;

    st_t        st;
    logic [1:0] q;
    logic [15:0] cnt;
    logic [15:0] prer;
    logic [3:0] bitn;
    logic [7:0] txsh, rxsh, txr, rxr, ctr;
    logic       c_sta, c_sto, c_rd, c_wr, c_ack, pend;
    logic       tip, iflag, al, busy, rxack;
    logic       scl_q, sda_q;
    logic       acc, ok, bval;
    logic       bit_chk, start_chk, stop_seen, al_evt;
    logic [7:0] rd_val;

    // access detection: one-cycle acknowledge per access
    always_comb begin
        acc = cyc_i & stb_i & ~ack_o;
    end

    // read data mux
    always_comb begin
        case (adr_i)
            3'd0:    rd_val = prer[7:0];
            3'd1:    rd_val = prer[15:8];
            3'd2:    rd_val = ctr;
            3'd3:    rd_val = rxr;
            3'd4:    rd_val = {rxack, busy, al, 3'b000, tip, iflag};
            default: rd_val = 8'h00;
        endcase
    end

    // data-bit value driven during a BIT step
    always_comb begin
        if (bitn == 4'd8)
            bval = c_rd ? c_ack : 1'b1;
        else
            bval = c_wr ? txsh[7] : 1'b1;
    end

    // line drive: function of state and quarter
    always_comb begin
        scl_o = 1'b1;
        sda_o = 1'b1;
        case (st)
            ST_IDLE: begin
                scl_o = 1'b1; sda_o = 1'b1;
            end
            ST_HOLD: begin
                scl_o = 1'b0; sda_o = 1'b1;
            end
            ST_START: begin
                case (q)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b1; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b1; end
                    2'd2:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b0; sda_o = 1'b0; end
                endcase
            end
            ST_BIT: begin
                scl_o = (q == 2'd2);
                sda_o = bval;
            end
            ST_STOP: begin
                case (q)
                    2'd0:    begin scl_o = 1'b0; sda_o = 1'b0; end
                    2'd1:    begin scl_o = 1'b1; sda_o = 1'b0; end
                    default: begin scl_o = 1'b1; sda_o = 1'b1; end
                endcase
            end
            default: begin
                scl_o = 1'b1; sda_o = 1'b1;
            end
        endcase
    end

    // a quarter with the clock released waits for the bus clock to go high
    always_comb begin
        ok = (~scl_o) | scl_i;
    end

    // arbitration detection
    always_comb begin
        bit_chk   = (st == ST_BIT) && (q == 2'd2) && scl_i && !sda_i &&
                    ((bitn < 4'd8) ? (c_wr && txsh[7]) : (c_rd && c_ack));
        start_chk = (st == ST_START) && (q == 2'd1) && scl_i && !sda_i;
        stop_seen = scl_i && scl_q && sda_i && !sda_q &&
                    ((st == ST_START) || (st == ST_BIT));
        al_evt    = bit_chk | start_chk | stop_seen;
    end

    assign inta_o = iflag & ctr[6];

    always_ff @(posedge clk) begin
        if (rst) begin
            prer  <= 16'hFFFF;
            ctr   <= 8'h00;
            txr   <= 8'h00;
            rxr   <= 8'h00;
            st    <= ST_IDLE;
            q     <= 2'd0;
            cnt   <= 16'd0;
            bitn  <= 4'd0;
            txsh  <= 8'h00;
            rxsh  <= 8'h00;
            c_sta <= 1'b0;
            c_sto <= 1'b0;
            c_rd  <= 1'b0;
            c_wr  <= 1'b0;
            c_ack <= 1'b0;
            pend  <= 1'b0;
            tip   <= 1'b0;
            iflag <= 1'b0;
            al    <= 1'b0;
            busy  <= 1'b0;
            rxack <= 1'b0;
            scl_q <= 1'b1;
            sda_q <= 1'b1;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            // bus sampling
            scl_q <= scl_i;
            sda_q <= sda_i;
            if (scl_i && scl_q) begin
                if (!sda_i && sda_q)      busy <= 1'b1;   // START on bus
                else if (sda_i && !sda_q) busy <= 1'b0;   // STOP on bus
            end

            // register bus access
            ack_o <= acc;
            if (acc) begin
                dat_o <= rd_val;
                case (adr_i)
                    3'd0: if (we_i) prer[7:0]  <= dat_i;
                    3'd1: if (we_i) prer[15:8] <= dat_i;
                    3'd2: if (we_i) ctr <= {dat_i[7:6], 6'b000000};
                    3'd3: if (we_i) txr <= dat_i;
                    3'd4: if (we_i) begin
                        if (dat_i[0]) iflag <= 1'b0;
                        if ((dat_i[6] | dat_i[5] | dat_i[4]) && ctr[7]) begin
                            c_sta <= dat_i[7];
                            c_sto <= dat_i[6];
                            c_rd  <= dat_i[5];
                            c_wr  <= dat_i[4];
                            c_ack <= dat_i[3];
                            pend  <= 1'b1;
                            if (dat_i[5] | dat_i[4]) tip <= 1'b1;
                            if (dat_i[7]) al <= 1'b0;
                        end
                    end
                    default: ;
                endcase
            end

            // command sequencer
            if (al_evt) begin
                st    <= ST_IDLE;
                q     <= 2'd0;
                tip   <= 1'b0;
                al    <= 1'b1;
                iflag <= 1'b1;
                pend  <= 1'b0;
            end else begin
                case (st)
                    ST_IDLE, ST_HOLD: begin
                        if (pend) begin
                            pend <= 1'b0;
                            cnt  <= prer;
                            q    <= 2'd0;
                            bitn <= 4'd0;
                            if (c_sta) begin
                                st <= ST_START; q <= (st == ST_HOLD) ? 2'd0 : 2'd1;
                            end else if (c_rd | c_wr) begin
                                st   <= ST_BIT;
                                txsh <= txr;
                            end else begin
                                st <= ST_STOP;
                            end
                        end
                    end

                    default: begin
                        if (ok) begin
                            if (cnt != 16'd0) begin
                                cnt <= cnt - 16'd1;
                            end else begin
                                cnt <= prer;
                                case (st)
                                    ST_START: begin
                                        if (q != 2'd3) begin
                                            q <= q + 2'd1;
                                        end else begin
                                            q    <= 2'd0;
                                            bitn <= 4'd0;
                                            txsh <= txr;
                                            if (c_rd | c_wr) st <= ST_BIT;
                                            else if (c_sto)  st <= ST_STOP;
                                            else             st <= ST_HOLD;
                                        end
                                    end

                                    ST_BIT: begin
                                        if (q != 2'd3) begin
                                            q <= q + 2'd1;
                                            if (q == 2'd2) begin
                                                if (bitn == 4'd8) begin
                                                    if (c_wr) rxack <= sda_i;
                                                end else if (c_rd) begin
                                                    rxsh <= {rxsh[6:0], sda_i};
                                                end
                                            end
                                        end else begin
                                            q <= 2'd0;
                                            if (bitn == 4'd8) begin
                                                if (c_rd) rxr <= rxsh;
                                                if (c_sto) begin
                                                    st <= ST_STOP;
                                                end else begin
                                                    st    <= ST_HOLD;
                                                    iflag <= 1'b1;
                                                    tip   <= 1'b0;
                                                end
                                            end else begin
                                                bitn <= bitn + 4'd1;
                                                txsh <= {txsh[6:0], 1'b0};
                                            end
                                        end
                                    end

                                    ST_STOP: begin
                                        if (q != 2'd2) begin
                                            q <= q + 2'd1;
                                        end else begin
                                            q     <= 2'd0;
                                            st    <= ST_IDLE;
                                            iflag <= 1'b1;
                                            tip   <= 1'b0;
                                        end
                                    end

                                    default: ;
                                endcase
                            end
                        end
                    end
                endcase
            end
        end
    end

endmodule
