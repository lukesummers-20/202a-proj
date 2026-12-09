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

    // ---------------- state ----------------
    logic [7:0] spcr;
    logic [7:0] sper;
    logic [7:0] dat_r;
    logic       ack_r;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wrp, wwp, rrp, rwp;
    logic [2:0] wcnt, rcnt;

    logic       busy;
    logic [3:0] ebit;
    logic [11:0] cnt;
    logic [7:0] tx_sh, rx_sh;
    logic       spif, wcol;
    logic [1:0] tc;

    // ---------------- combinational helpers ----------------
    logic       bus_acc, bus_wr, bus_rd;
    logic       spe_n;
    logic [3:0] rc;
    logic [11:0] hm1;
    logic       tick, done, load, push, rpop;
    logic       wfull, wempty, rfull, rempty;

    always_comb begin
        bus_acc = cyc_i & stb_i & ~ack_r;
        bus_wr  = bus_acc & we_i;
        bus_rd  = bus_acc & ~we_i;
        spe_n   = (bus_wr && (adr_i == 2'd0)) ? dat_i[6] : spcr[6];

        rc = {sper[1:0], spcr[1:0]};
        hm1 = 12'd0;
        case (rc)
            4'd0:  hm1 = 12'd0;
            4'd1:  hm1 = 12'd1;
            4'd2:  hm1 = 12'd3;
            4'd3:  hm1 = 12'd15;
            4'd4:  hm1 = 12'd31;
            4'd5:  hm1 = 12'd7;
            4'd6:  hm1 = 12'd63;
            4'd7:  hm1 = 12'd127;
            4'd8:  hm1 = 12'd255;
            4'd9:  hm1 = 12'd511;
            4'd10: hm1 = 12'd1023;
            4'd11: hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase

        tick  = busy && (cnt == hm1);
        done  = tick && (ebit == 4'd15);

        wfull  = (wcnt == 3'd4);
        wempty = (wcnt == 3'd0);
        rfull  = (rcnt == 3'd4);
        rempty = (rcnt == 3'd0);

        load = (wcnt != 3'd0) && (!busy || done);
        push = bus_wr && (adr_i == 2'd2) && spcr[6] && !wfull;
        rpop = bus_rd && (adr_i == 2'd2) && !rempty;
    end

    always_comb begin
        inta_o = spif & spcr[7];
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            dat_r  <= 8'h00;
            ack_r  <= 1'b0;
            wrp    <= 2'd0;
            wwp    <= 2'd0;
            wcnt   <= 3'd0;
            rrp    <= 2'd0;
            rwp    <= 2'd0;
            rcnt   <= 3'd0;
            busy   <= 1'b0;
            ebit   <= 4'd0;
            cnt    <= 12'd0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
            mosi_o <= 1'b0;
            sck_o  <= 1'b0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            tc     <= 2'd0;
        end else begin
            ack_r <= bus_acc;

            // register writes
            if (bus_wr && (adr_i == 2'd0))
                spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (bus_wr && (adr_i == 2'd3))
                sper <= dat_i;

            // register reads
            if (bus_rd) begin
                case (adr_i)
                    2'd0: dat_r <= spcr;
                    2'd1: dat_r <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_r <= rmem[rrp];
                    2'd3: dat_r <= sper;
                endcase
            end

            if (!spe_n) begin
                // core disabled: clear everything
                wrp   <= 2'd0;
                wwp   <= 2'd0;
                wcnt  <= 3'd0;
                rrp   <= 2'd0;
                rwp   <= 2'd0;
                rcnt  <= 3'd0;
                busy  <= 1'b0;
                ebit  <= 4'd0;
                cnt   <= 12'd0;
                sck_o <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tc    <= 2'd0;
            end else begin
                // ---- flags ----
                if (done && (tc == sper[7:6]))
                    spif <= 1'b1;
                else if (bus_wr && (adr_i == 2'd1) && dat_i[7])
                    spif <= 1'b0;

                if (bus_wr && (adr_i == 2'd2) && spcr[6] && wfull)
                    wcol <= 1'b1;
                else if (bus_wr && (adr_i == 2'd1) && dat_i[6])
                    wcol <= 1'b0;

                if (done)
                    tc <= (tc == sper[7:6]) ? 2'd0 : (tc + 2'd1);

                // ---- write FIFO ----
                if (push) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (load)
                    wrp <= wrp + 2'd1;
                if (push && !load)
                    wcnt <= wcnt + 3'd1;
                else if (load && !push)
                    wcnt <= wcnt - 3'd1;

                // ---- read FIFO ----
                if (done) begin
                    rmem[rwp] <= {rx_sh[6:0], miso_i};
                    rwp <= rwp + 2'd1;
                end
                if (rpop)
                    rrp <= rrp + 2'd1;
                if (done && !rpop)
                    rcnt <= rcnt + 3'd1;
                else if (rpop && !done)
                    rcnt <= rcnt - 3'd1;

                // ---- transfer engine ----
                if (!busy) begin
                    sck_o <= spcr[3];
                    cnt   <= 12'd0;
                    ebit  <= 4'd0;
                end else if (tick) begin
                    cnt  <= 12'd0;
                    ebit <= ebit + 4'd1;
                    sck_o <= ~sck_o;
                    if (ebit[0])
                        rx_sh <= {rx_sh[6:0], miso_i};
                    if (!spcr[2]) begin
                        // CPHA = 0: shift out on trailing edges
                        if (ebit[0] && (ebit != 4'd15)) begin
                            mosi_o <= tx_sh[7];
                            tx_sh  <= {tx_sh[6:0], 1'b0};
                        end
                    end else begin
                        // CPHA = 1: shift out on leading edges
                        if (!ebit[0]) begin
                            mosi_o <= tx_sh[7];
                            tx_sh  <= {tx_sh[6:0], 1'b0};
                        end
                    end
                end else begin
                    cnt <= cnt + 12'd1;
                end

                // start / continue a transfer (overrides above)
                if (load) begin
                    busy   <= 1'b1;
                    cnt    <= 12'd0;
                    ebit   <= 4'd0;
                    tx_sh  <= spcr[2] ? wmem[wrp] : {wmem[wrp][6:0], 1'b0};
                    if (!spcr[2]) mosi_o <= wmem[wrp][7];
                end else if (done) begin
                    busy <= 1'b0;
                end
            end
        end
    end

    assign ack_o = ack_r;
    assign dat_o = dat_r;

endmodule
