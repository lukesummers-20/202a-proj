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

    // ------------------------------------------------------------------
    // State
    // ------------------------------------------------------------------
    logic [7:0] spcr;
    logic [7:0] sper;

    logic [7:0] wmem [0:3];
    logic [1:0] wrp, wwp;
    logic [2:0] wcnt;

    logic [7:0] rmem [0:3];
    logic [1:0] rrp, rwp;
    logic [2:0] rcnt;

    logic       busy;
    logic [3:0] ebit;
    logic [11:0] cnt;
    logic [7:0] tsh;
    logic [7:0] rsh;
    logic       spif;
    logic       wcol;
    logic [1:0] blk;

    // ------------------------------------------------------------------
    // Combinational helpers
    // ------------------------------------------------------------------
    logic       spe, cpol, cpha;
    logic       bus_acc;
    logic       wfull, wempty, rfull, rempty;
    logic [7:0] whead;
    logic       wr_push, wr_wcol, wr_pop, rd_pop, rx_push;
    logic       ev, last_e, leading, samp;
    logic [7:0] rx_full;
    logic [11:0] hm1;

    always_comb begin
        spe      = spcr[6];
        cpol     = spcr[3];
        cpha     = spcr[2];
        bus_acc  = cyc_i & stb_i & ~ack_o;
        wfull    = (wcnt == 3'd4);
        wempty   = (wcnt == 3'd0);
        rfull    = (rcnt == 3'd4);
        rempty   = (rcnt == 3'd0);
        whead    = wmem[wrp];

        wr_push  = bus_acc & we_i  & (adr_i == 2'd2) & spe & ~wfull;
        wr_wcol  = bus_acc & we_i  & (adr_i == 2'd2) & spe &  wfull;
        rd_pop   = bus_acc & ~we_i & (adr_i == 2'd2) & ~rempty;

        ev       = busy & (cnt == 12'd0);
        last_e   = (ebit == 4'd15);
        leading  = ~ebit[0];
        samp     = cpha ? ebit[0] : ~ebit[0];

        wr_pop   = spe & ~wempty & (~busy | (ev & last_e));
        rx_push  = spe & ev & last_e;

        rx_full  = cpha ? {rsh[6:0], miso_i} : rsh;

        // half period minus one, from rate code {ESPR, SPR}
        case ({sper[1:0], spcr[1:0]})
            4'd0:    hm1 = 12'd0;     // period 2
            4'd1:    hm1 = 12'd1;     // period 4
            4'd2:    hm1 = 12'd3;     // period 8
            4'd3:    hm1 = 12'd15;    // period 32
            4'd4:    hm1 = 12'd31;    // period 64
            4'd5:    hm1 = 12'd7;     // period 16
            4'd6:    hm1 = 12'd63;    // period 128
            4'd7:    hm1 = 12'd127;   // period 256
            4'd8:    hm1 = 12'd255;   // period 512
            4'd9:    hm1 = 12'd511;   // period 1024
            4'd10:   hm1 = 12'd1023;  // period 2048
            4'd11:   hm1 = 12'd2047;  // period 4096
            default: hm1 = 12'd0;
        endcase
    end

    always_comb begin
        inta_o = spif & spcr[7];
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            busy   <= 1'b0;
            ebit   <= 4'd0;
            cnt    <= 12'd0;
            tsh    <= 8'h00;
            rsh    <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            blk    <= 2'd0;
            wrp    <= 2'd0;
            wwp    <= 2'd0;
            wcnt   <= 3'd0;
            rrp    <= 2'd0;
            rwp    <= 2'd0;
            rcnt   <= 3'd0;
        end else begin
            ack_o <= bus_acc;

            // ---------------- bus access ----------------
            if (bus_acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                    if (wr_wcol) wcol <= 1'b1;
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr | 8'h10;
                        2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                        2'd2: dat_o <= rmem[rrp];
                        2'd3: dat_o <= sper;
                        default: ;
                    endcase
                end
            end

            if (!spe) begin
                // ---------------- disabled core ----------------
                busy  <= 1'b0;
                cnt   <= 12'd0;
                ebit  <= 4'd0;
                sck_o <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                blk   <= 2'd0;
                wcnt  <= 3'd0;
                wrp   <= 2'd0;
                wwp   <= 2'd0;
                rcnt  <= 3'd0;
                rrp   <= 2'd0;
                rwp   <= 2'd0;
            end else begin
                // ---------------- FIFOs ----------------
                if (wr_push) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wr_pop) wrp <= wrp + 2'd1;
                wcnt <= wcnt + (wr_push ? 3'd1 : 3'd0) - (wr_pop ? 3'd1 : 3'd0);

                if (rx_push) begin
                    rmem[rwp] <= rx_full;
                    rwp <= rwp + 2'd1;
                end
                if (rd_pop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + (rx_push ? 3'd1 : 3'd0) - (rd_pop ? 3'd1 : 3'd0);

                // ---------------- SPI engine ----------------
                if (!busy) begin
                    sck_o <= cpol;
                    if (wr_pop) begin
                        busy   <= 1'b1;
                        ebit   <= 4'd0;
                        cnt    <= hm1;
                        tsh    <= whead;
                        mosi_o <= whead[7];
                    end
                end else if (cnt != 12'd0) begin
                    cnt <= cnt - 12'd1;
                end else begin
                    // half-period event: toggle sck
                    cnt   <= hm1;
                    sck_o <= ~sck_o;

                    if (samp) rsh <= {rsh[6:0], miso_i};

                    if (last_e) begin
                        // byte complete
                        if (blk == sper[7:6]) begin
                            spif <= 1'b1;
                            blk  <= 2'd0;
                        end else begin
                            blk <= blk + 2'd1;
                        end
                        if (wr_pop) begin
                            // chain next byte immediately
                            ebit   <= 4'd0;
                            tsh    <= whead;
                            mosi_o <= whead[7];
                        end else begin
                            busy <= 1'b0;
                        end
                    end else begin
                        ebit <= ebit + 4'd1;
                        if (leading) begin
                            if (cpha) begin
                                mosi_o <= tsh[7];
                                tsh    <= {tsh[6:0], 1'b0};
                            end
                        end else begin
                            if (!cpha) begin
                                mosi_o <= tsh[6];
                                tsh    <= {tsh[6:0], 1'b0};
                            end
                        end
                    end
                end
            end
        end
    end

endmodule
