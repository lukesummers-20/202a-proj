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
        IDLE, R1, R2, R3, B0, B1, B2, B3, T0, T1, T2
    } st_t;

    st_t         st;
    logic [15:0] prer, cnt;
    logic [7:0]  txr, rxr, rxsh, sh;
    logic [3:0]  bitcnt;
    logic        en, ien, if_r, tip, al, busy, rxack;
    logic        wr_c, rd_c, sto_c, ack_c;
    logic        scl_q, sda_q;

    logic acc, wait_state, adv;
    logic start_det, stop_det, arb_chk;
    logic bitval;

    assign acc = cyc_i & stb_i & ~ack_o;

    assign start_det = scl_i & scl_q & sda_q & ~sda_i;
    assign stop_det  = scl_i & scl_q & ~sda_q & sda_i;

    assign wait_state = (st == R2) || (st == B2) || (st == T2);
    assign adv = wait_state ? ((cnt == 16'd0) && scl_i) : (cnt == 16'd0);

    assign arb_chk = ((st == B2) || (st == B3)) && scl_i && scl_q && sda_o && !sda_i &&
                     (((bitcnt != 4'd8) && wr_c) || ((bitcnt == 4'd8) && rd_c && ack_c));

    always_comb begin
        if (bitcnt != 4'd8) bitval = wr_c ? sh[7] : 1'b1;
        else                bitval = wr_c ? 1'b1 : ack_c;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st     <= IDLE;
            prer   <= 16'hFFFF;
            cnt    <= 16'd0;
            txr    <= 8'h00;
            rxr    <= 8'h00;
            rxsh   <= 8'h00;
            sh     <= 8'h00;
            bitcnt <= 4'd0;
            en     <= 1'b0;
            ien    <= 1'b0;
            if_r   <= 1'b0;
            tip    <= 1'b0;
            al     <= 1'b0;
            busy   <= 1'b0;
            rxack  <= 1'b0;
            wr_c   <= 1'b0;
            rd_c   <= 1'b0;
            sto_c  <= 1'b0;
            ack_c  <= 1'b0;
            scl_q  <= 1'b1;
            sda_q  <= 1'b1;
            scl_o  <= 1'b1;
            sda_o  <= 1'b1;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
        end else begin
            ack_o  <= cyc_i & stb_i & ~ack_o;
            scl_q  <= scl_i;
            sda_q  <= sda_i;
            inta_o <= if_r & ien;

            // bus busy tracking
            if (!en)             busy <= 1'b0;
            else if (start_det)  busy <= 1'b1;
            else if (stop_det)   busy <= 1'b0;

            // prescale counter default
            if (adv)                          cnt <= prer;
            else if (wait_state && !scl_i)    cnt <= prer;
            else if (cnt != 16'd0)            cnt <= cnt - 16'd1;

            // register reads
            if (acc && !we_i) begin
                case (adr_i)
                    3'd0:    dat_o <= prer[7:0];
                    3'd1:    dat_o <= prer[15:8];
                    3'd2:    dat_o <= {en, ien, 6'b000000};
                    3'd3:    dat_o <= rxr;
                    3'd4:    dat_o <= {rxack, busy, al, 3'b000, tip, if_r};
                    default: dat_o <= 8'h00;
                endcase
            end

            // register writes
            if (acc && we_i) begin
                case (adr_i)
                    3'd0: prer[7:0]  <= dat_i;
                    3'd1: prer[15:8] <= dat_i;
                    3'd2: begin
                        en  <= dat_i[7];
                        ien <= dat_i[6];
                    end
                    3'd3: txr <= dat_i;
                    3'd4: begin
                        if (dat_i[0]) if_r <= 1'b0;
                        if (en && (dat_i[6] | dat_i[5] | dat_i[4])) begin
                            wr_c   <= dat_i[4];
                            rd_c   <= dat_i[5];
                            sto_c  <= dat_i[6];
                            ack_c  <= dat_i[3];
                            sh     <= txr;
                            bitcnt <= 4'd0;
                            cnt    <= prer;
                            tip    <= dat_i[5] | dat_i[4];
                            if (dat_i[7]) begin
                                al <= 1'b0;
                                if (scl_o) st <= R2;
                                else begin
                                    st    <= R1;
                                    sda_o <= 1'b1;
                                end
                            end else if (dat_i[5] | dat_i[4]) begin
                                scl_o <= 1'b0;
                                st    <= B0;
                            end else if (scl_o) begin
                                scl_o <= 1'b0;
                                st    <= T0;
                            end else begin
                                sda_o <= 1'b0;
                                st    <= T1;
                            end
                        end
                    end
                    default: ;
                endcase
            end

            // core state machine
            if (arb_chk || (stop_det && st != IDLE)) begin
                scl_o <= 1'b1;
                sda_o <= 1'b1;
                st    <= IDLE;
                tip   <= 1'b0;
                al    <= 1'b1;
                if_r  <= 1'b1;
            end else begin
                case (st)
                    IDLE: ;
                    R1: if (adv) begin
                        scl_o <= 1'b1;
                        st    <= R2;
                    end
                    R2: if (adv) begin
                        sda_o <= 1'b0;
                        st    <= R3;
                    end
                    R3: if (adv) begin
                        scl_o <= 1'b0;
                        st    <= B0;
                    end
                    B0: if (adv) begin
                        sda_o <= bitval;
                        st    <= B1;
                    end
                    B1: if (adv) begin
                        scl_o <= 1'b1;
                        st    <= B2;
                    end
                    B2: if (adv) begin
                        if (rd_c && bitcnt != 4'd8) rxsh <= {rxsh[6:0], sda_i};
                        if (wr_c && bitcnt == 4'd8) rxack <= sda_i;
                        st <= B3;
                    end
                    B3: if (adv) begin
                        scl_o <= 1'b0;
                        if (bitcnt == 4'd8) begin
                            if (sto_c) st <= T0;
                            else begin
                                st   <= IDLE;
                                tip  <= 1'b0;
                                if_r <= 1'b1;
                                if (rd_c) rxr <= rxsh;
                            end
                        end else begin
                            bitcnt <= bitcnt + 4'd1;
                            sh     <= {sh[6:0], 1'b0};
                            st     <= B0;
                        end
                    end
                    T0: if (adv) begin
                        sda_o <= 1'b0;
                        st    <= T1;
                    end
                    T1: if (adv) begin
                        scl_o <= 1'b1;
                        st    <= T2;
                    end
                    T2: if (adv) begin
                        sda_o <= 1'b1;
                        st    <= IDLE;
                        tip   <= 1'b0;
                        if_r  <= 1'b1;
                        if (rd_c) rxr <= rxsh;
                    end
                    default: st <= IDLE;
                endcase
            end
        end
    end

endmodule
