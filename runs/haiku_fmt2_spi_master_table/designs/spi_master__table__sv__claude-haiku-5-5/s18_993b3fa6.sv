module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);

    // ---------------- registers ----------------
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [1:0] icnt_cnt;
    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwptr, wrptr, rwptr, rrptr;
    logic [2:0] wcount, rcount;
    logic       busy, sck_r;
    logic [11:0] cnt;
    logic [3:0] e;
    logic [7:0] tx_sh, rx_sh;

    // ---------------- decode ----------------
    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [3:0]  code;
    logic [11:0] hm1;     // half period minus one (clk cycles)
    assign code = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (code)
            4'b0000: hm1 = 12'd0;
            4'b0001: hm1 = 12'd1;
            4'b0010: hm1 = 12'd3;
            4'b0011: hm1 = 12'd15;
            4'b0100: hm1 = 12'd31;
            4'b0101: hm1 = 12'd7;
            4'b0110: hm1 = 12'd63;
            4'b0111: hm1 = 12'd127;
            4'b1000: hm1 = 12'd255;
            4'b1001: hm1 = 12'd511;
            4'b1010: hm1 = 12'd1023;
            4'b1011: hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    logic acc, wr_spdr, rd_spdr, wpush, rpop, start, tick, done;
    logic wfull, wempty, rfull, rempty;
    logic [7:0] rx_next;

    assign acc     = cyc_i & stb_i & ~ack_o;
    assign wr_spdr = acc &  we_i & (adr_i == 2'd2);
    assign rd_spdr = acc & ~we_i & (adr_i == 2'd2);
    assign wfull   = (wcount == 3'd4);
    assign wempty  = (wcount == 3'd0);
    assign rfull   = (rcount == 3'd4);
    assign rempty  = (rcount == 3'd0);
    assign wpush   = wr_spdr & spe & ~wfull;
    assign rpop    = rd_spdr & ~rempty;
    assign start   = spe & ~busy & ~wempty;
    assign tick    = (cnt == hm1);
    assign done    = busy & tick & (e == 4'd15);
    assign rx_next = {rx_sh[6:0], miso_i};

    always_comb begin
        sck_o  = sck_r & spe;
        inta_o = spif & spcr[7];
        mosi_o = mosi_o_r;
    end

    logic mosi_o_r;

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr      <= 8'h10;
            sper      <= 8'h00;
            ack_o     <= 1'b0;
            dat_o     <= 8'h00;
            spif      <= 1'b0;
            wcol      <= 1'b0;
            icnt_cnt  <= 2'd0;
            wwptr     <= 2'd0;
            wrptr     <= 2'd0;
            rwptr     <= 2'd0;
            rrptr     <= 2'd0;
            wcount    <= 3'd0;
            rcount    <= 3'd0;
            busy      <= 1'b0;
            sck_r     <= 1'b0;
            cnt       <= 12'd0;
            e         <= 4'd0;
            tx_sh     <= 8'h00;
            rx_sh     <= 8'h00;
            mosi_o_r  <= 1'b0;
        end else begin
            ack_o <= acc;

            // ---------- bus writes ----------
            if (acc & we_i) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            // ---------- bus reads ----------
            if (acc & ~we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_o <= rmem[rrptr];
                    2'd3: dat_o <= sper;
                    default: ;
                endcase
            end

            // ---------- write FIFO storage ----------
            if (wpush) wmem[wwptr] <= dat_i;

            // ---------- read FIFO storage ----------
            if (done) rmem[rwptr] <= rx_next;

            if (!spe) begin
                // Disabled: abandon everything
                busy     <= 1'b0;
                sck_r    <= 1'b0;
                cnt      <= 12'd0;
                e        <= 4'd0;
                icnt_cnt <= 2'd0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
                wwptr    <= 2'd0;
                wrptr    <= 2'd0;
                rwptr    <= 2'd0;
                rrptr    <= 2'd0;
                wcount   <= 3'd0;
                rcount   <= 3'd0;
            end else begin
                // WCOL set on write while full
                if (wr_spdr & wfull) wcol <= 1'b1;

                // Write FIFO pointers / count
                if (wpush) wwptr <= wwptr + 2'd1;
                case ({wpush, start})
                    2'b10: wcount <= wcount + 3'd1;
                    2'b01: wcount <= wcount - 3'd1;
                    default: wcount <= wcount;
                endcase

                // Read FIFO pointers / count
                if (rpop) rrptr <= rrptr + 2'd1;
                if (done) rwptr <= rwptr + 2'd1;
                case ({done, rpop})
                    2'b10: rcount <= rcount + 3'd1;
                    2'b01: rcount <= rcount - 3'd1;
                    default: rcount <= rcount;
                endcase

                // Transfer engine
                if (!busy) begin
                    sck_r <= cpol;
                    if (start) begin
                        busy     <= 1'b1;
                        cnt      <= 12'd0;
                        e        <= 4'd0;
                        tx_sh    <= wmem[wrptr];
                        mosi_o_r <= wmem[wrptr][7];
                        wrptr    <= wrptr + 2'd1;
                    end
                end else if (tick) begin
                    cnt   <= 12'd0;
                    sck_r <= ~sck_r;
                    e     <= e + 4'd1;
                    if (cpha == 1'b0) begin
                        // CPHA=0: sample on trailing, change mosi on trailing
                        if (e[0]) begin
                            rx_sh    <= rx_next;
                            tx_sh    <= {tx_sh[6:0], 1'b0};
                            mosi_o_r <= tx_sh[6];
                        end
                    end else begin
                        // CPHA=1: change mosi on leading, sample on trailing
                        if (!e[0]) begin
                            mosi_o_r <= tx_sh[7];
                        end else begin
                            rx_sh <= rx_next;
                            tx_sh <= {tx_sh[6:0], 1'b0};
                        end
                    end
                    if (done) begin
                        busy <= 1'b0;
                        if (icnt_cnt == sper[7:6]) begin
                            spif     <= 1'b1;
                            icnt_cnt <= 2'd0;
                        end else begin
                            icnt_cnt <= icnt_cnt + 2'd1;
                        end
                    end
                end else begin
                    cnt <= cnt + 12'd1;
                end
            end
        end
    end

endmodule
