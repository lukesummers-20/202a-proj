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

    // Registers
    logic [7:0] spcr;
    logic [7:0] sper;
    logic       spif;
    logic       wcol;

    // Core state
    logic       busy;
    logic [10:0] cnt;
    logic [10:0] hm1;
    logic [3:0] k;
    logic [7:0] tx;
    logic [7:0] rx;
    logic [1:0] blkcnt;

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [1:0] wptr, rptr;
    logic [2:0] wcnt;
    logic [7:0] rmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    // Combinational helpers
    logic       acc;
    logic       wr_spdr;
    logic       wpush;
    logic       wstart;
    logic       rpop;
    logic       rpush;
    logic       spe_next;
    logic       wfull, wempty, rffull, rfempty;
    logic [7:0] spsr_val;
    logic       cpol, cpha;
    logic       shift_now;

    always_comb begin
        acc      = cyc_i & stb_i & ~ack_o;
        cpol     = spcr[3];
        cpha     = spcr[2];
        wfull    = (wcnt == 3'd4);
        wempty   = (wcnt == 3'd0);
        rffull   = (rcnt == 3'd4);
        rfempty  = (rcnt == 3'd0);
        spsr_val = {spif, wcol, 2'b00, wfull, wempty, rffull, rfempty};
        spe_next = spcr[6];
        if (acc && we_i && (adr_i == 2'd0)) spe_next = dat_i[6];
        wr_spdr  = acc & we_i & (adr_i == 2'd2) & spcr[6];
        wpush    = wr_spdr & ~wfull;
        wstart   = spcr[6] & ~busy & (wcnt != 3'd0);
        rpop     = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
        rpush    = busy & (cnt == 11'd0) & (k == 4'd15);
        shift_now = cpha ? (~k[0] & (k != 4'd0)) : (k[0] & (k != 4'd15));
        inta_o   = spif & spcr[7];
    end

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    hm1 = 11'd0;
            4'd1:    hm1 = 11'd1;
            4'd2:    hm1 = 11'd3;
            4'd3:    hm1 = 11'd15;
            4'd4:    hm1 = 11'd31;
            4'd5:    hm1 = 11'd7;
            4'd6:    hm1 = 11'd63;
            4'd7:    hm1 = 11'd127;
            4'd8:    hm1 = 11'd255;
            4'd9:    hm1 = 11'd511;
            4'd10:   hm1 = 11'd1023;
            4'd11:   hm1 = 11'd2047;
            default: hm1 = 11'd2047;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            busy    <= 1'b0;
            sck_o   <= 1'b0;
            mosi_o  <= 1'b0;
            cnt     <= '0;
            k       <= '0;
            tx      <= '0;
            rx      <= '0;
            blkcnt  <= '0;
            wptr    <= '0;
            rptr    <= '0;
            wcnt    <= '0;
            rwp     <= '0;
            rrp     <= '0;
            rcnt    <= '0;
        end else begin
            ack_o <= acc;

            // Bus reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                    2'd1: dat_o <= spsr_val;
                    2'd2: dat_o <= rmem[rrp];
                    2'd3: dat_o <= sper;
                    default: dat_o <= 8'h00;
                endcase
            end

            // Bus writes to registers
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe_next) begin
                // Core disabled: clear everything
                busy    <= 1'b0;
                sck_o   <= 1'b0;
                mosi_o  <= 1'b0;
                cnt     <= '0;
                k       <= '0;
                blkcnt  <= '0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                wptr    <= '0;
                rptr    <= '0;
                wcnt    <= '0;
                rwp     <= '0;
                rrp     <= '0;
                rcnt    <= '0;
            end else begin
                // WCOL on write to full FIFO
                if (wr_spdr && wfull) wcol <= 1'b1;

                // Write FIFO
                if (wpush) begin
                    wmem[wptr] <= dat_i;
                    wptr <= wptr + 2'd1;
                end
                if (wstart) rptr <= rptr + 2'd1;
                if (wpush && !wstart) wcnt <= wcnt + 3'd1;
                else if (wstart && !wpush) wcnt <= wcnt - 3'd1;

                // Read FIFO
                if (rpop) rrp <= rrp + 2'd1;
                if (rpush) begin
                    rmem[rwp] <= {rx[6:0], miso_i};
                    rwp <= rwp + 2'd1;
                end
                if (rpush && !rpop) rcnt <= rcnt + 3'd1;
                else if (rpop && !rpush) rcnt <= rcnt - 3'd1;

                // Transfer engine
                if (!busy) begin
                    sck_o <= cpol;
                    if (wstart) begin
                        busy   <= 1'b1;
                        k      <= 4'd0;
                        cnt    <= hm1;
                        tx     <= wmem[rptr];
                        mosi_o <= wmem[rptr][7];
                    end
                end else if (cnt != 11'd0) begin
                    cnt <= cnt - 11'd1;
                end else begin
                    sck_o <= ~sck_o;
                    k     <= k + 4'd1;
                    cnt   <= hm1;
                    if (shift_now) begin
                        tx     <= {tx[6:0], 1'b0};
                        mosi_o <= tx[6];
                    end
                    if (k[0]) rx <= {rx[6:0], miso_i};
                    if (k == 4'd15) begin
                        busy <= 1'b0;
                        if (blkcnt == sper[7:6]) begin
                            blkcnt <= '0;
                            spif   <= 1'b1;
                        end else begin
                            blkcnt <= blkcnt + 2'd1;
                        end
                    end
                end
            end
        end
    end

endmodule
