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

    // ----------------------------------------------------------------
    // State
    // ----------------------------------------------------------------
    logic [7:0]  spcr_q;
    logic [7:0]  sper_q;
    logic        spif_q;
    logic        wcol_q;
    logic [1:0]  icnt_cnt;
    logic [7:0]  wmem [4];
    logic [1:0]  wwr, wrd;
    logic [2:0]  wcnt;
    logic [7:0]  rmem [4];
    logic [1:0]  rwr, rrd;
    logic [2:0]  rcnt;
    logic        busy_q;
    logic        done_q;
    logic [11:0] hcnt;
    logic [3:0]  ecnt;
    logic        sck_q;
    logic [7:0]  txsr;
    logic [7:0]  rxsr;

    // ----------------------------------------------------------------
    // Combinational helpers
    // ----------------------------------------------------------------
    logic        spe, cpol, cpha;
    logic        acc, wfull, wempty, rfull, rempty;
    logic        start, wpush, wcol_set, rpop;
    logic [7:0]  readmux;
    logic [11:0] hmax;

    always_comb begin
        spe      = spcr_q[6];
        cpol     = spcr_q[3];
        cpha     = spcr_q[2];
        acc      = cyc_i & stb_i & ~ack_o;
        wfull    = (wcnt == 3'd4);
        wempty   = (wcnt == 3'd0);
        rfull    = (rcnt == 3'd4);
        rempty   = (rcnt == 3'd0);
        start    = ~busy_q & ~wempty;
        wpush    = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
        wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wfull;
        rpop     = acc & ~we_i & (adr_i == 2'd2) & ~rempty;

        // half period minus one, indexed by {ESPR, SPR}
        case ({sper_q[1:0], spcr_q[1:0]})
            4'b0000: hmax = 12'd0;
            4'b0001: hmax = 12'd1;
            4'b0010: hmax = 12'd3;
            4'b0011: hmax = 12'd15;
            4'b0100: hmax = 12'd31;
            4'b0101: hmax = 12'd7;
            4'b0110: hmax = 12'd63;
            4'b0111: hmax = 12'd127;
            4'b1000: hmax = 12'd255;
            4'b1001: hmax = 12'd511;
            4'b1010: hmax = 12'd1023;
            4'b1011: hmax = 12'd2047;
            default: hmax = 12'd0;
        endcase

        case (adr_i)
            2'd0:    readmux = spcr_q;
            2'd1:    readmux = {spif_q, wcol_q, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    readmux = rempty ? 8'h00 : rmem[rrd];
            default: readmux = sper_q;
        endcase
    end

    // Outputs derived from registers
    always_comb begin
        sck_o  = sck_q & spe;
        mosi_o = txsr[7];
        inta_o = spif_q & spcr_q[7];
    end

    // ----------------------------------------------------------------
    // Sequential logic
    // ----------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr_q   <= 8'h10;
            sper_q   <= 8'h00;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            spif_q   <= 1'b0;
            wcol_q   <= 1'b0;
            icnt_cnt <= 2'd0;
            wwr      <= 2'd0;
            wrd      <= 2'd0;
            wcnt     <= 3'd0;
            rwr      <= 2'd0;
            rrd      <= 2'd0;
            rcnt     <= 3'd0;
            busy_q   <= 1'b0;
            done_q   <= 1'b0;
            hcnt     <= 12'd0;
            ecnt     <= 4'd0;
            sck_q    <= 1'b0;
            txsr     <= 8'h00;
            rxsr     <= 8'h00;
        end else begin
            ack_o  <= acc;
            done_q <= 1'b0;

            // Register writes (always allowed)
            if (acc && we_i && (adr_i == 2'd0))
                spcr_q <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (acc && we_i && (adr_i == 2'd3))
                sper_q <= dat_i;
            if (acc && !we_i)
                dat_o <= readmux;

            if (!spe) begin
                // Disabled: abandon everything
                wwr      <= 2'd0;
                wrd      <= 2'd0;
                wcnt     <= 3'd0;
                rwr      <= 2'd0;
                rrd      <= 2'd0;
                rcnt     <= 3'd0;
                busy_q   <= 1'b0;
                hcnt     <= 12'd0;
                ecnt     <= 4'd0;
                sck_q    <= 1'b0;
                spif_q   <= 1'b0;
                wcol_q   <= 1'b0;
                icnt_cnt <= 2'd0;
            end else begin
                // ---- Write FIFO ----
                if (wpush) begin
                    wmem[wwr] <= dat_i;
                    wwr       <= wwr + 2'd1;
                end
                if (start)
                    wrd <= wrd + 2'd1;
                wcnt <= wcnt + {2'b0, wpush} - {2'b0, start};

                // ---- Read FIFO ----
                if (done_q) begin
                    rmem[rwr] <= rxsr;
                    rwr       <= rwr + 2'd1;
                end
                if (rpop)
                    rrd <= rrd + 2'd1;
                rcnt <= rcnt + {2'b0, done_q} - {2'b0, rpop};

                // ---- Transfer engine ----
                if (busy_q) begin
                    if (hcnt == hmax) begin
                        hcnt  <= 12'd0;
                        sck_q <= ~sck_q;
                        ecnt  <= ecnt + 4'd1;
                        // sample miso
                        if (ecnt[0] == cpha)
                            rxsr <= {rxsr[6:0], miso_i};
                        // shift out mosi
                        if ((ecnt[0] != cpha) && (ecnt != 4'd0) && (ecnt != 4'd15))
                            txsr <= {txsr[6:0], 1'b0};
                        if (ecnt == 4'd15) begin
                            busy_q <= 1'b0;
                            done_q <= 1'b1;
                        end
                    end else begin
                        hcnt <= hcnt + 12'd1;
                    end
                end else begin
                    sck_q <= cpol;
                    if (start) begin
                        busy_q <= 1'b1;
                        hcnt   <= 12'd0;
                        ecnt   <= 4'd0;
                        txsr   <= wmem[wrd];
                    end
                end

                // ---- Flags ----
                if (acc && we_i && (adr_i == 2'd1) && dat_i[7])
                    spif_q <= 1'b0;
                if (acc && we_i && (adr_i == 2'd1) && dat_i[6])
                    wcol_q <= 1'b0;
                if (wcol_set)
                    wcol_q <= 1'b1;
                if (done_q) begin
                    if (icnt_cnt == sper_q[7:6]) begin
                        spif_q   <= 1'b1;
                        icnt_cnt <= 2'd0;
                    end else begin
                        icnt_cnt <= icnt_cnt + 2'd1;
                    end
                end
            end
        end
    end

endmodule
