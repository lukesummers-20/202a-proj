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
    // Registers
    // ------------------------------------------------------------------
    logic       spie, spe, rsv5, cpol, cpha;
    logic [1:0] spr;
    logic [1:0] icnt;
    logic [3:0] rsv4;
    logic [1:0] espr;
    logic       spif, wcol;
    logic [1:0] tcnt;

    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_rd, wf_wr;
    logic [2:0] wf_cnt;

    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_rd, rf_wr;
    logic [2:0] rf_cnt;

    logic       busy;
    logic [3:0] ecnt;
    logic [11:0] dcnt;
    logic [7:0] txsh, rxsh;
    logic       sck, mosi, ack, inta;
    logic [7:0] dat_o_r;

    // ------------------------------------------------------------------
    // Combinational helpers
    // ------------------------------------------------------------------
    logic       access;
    logic       wr_spdr, rd_spdr;
    logic       wf_push, wf_pop, wf_coll;
    logic       rf_push, rf_pop;
    logic       tick, complete;
    logic [11:0] half;
    logic [7:0] spcr_val, spsr_val, sper_val;

    always_comb begin
        access   = cyc_i & stb_i & ~ack;
        wr_spdr  = access & we_i  & (adr_i == 2'd2);
        rd_spdr  = access & ~we_i & (adr_i == 2'd2);
        wf_push  = wr_spdr & spe & (wf_cnt != 3'd4);
        wf_coll  = wr_spdr & spe & (wf_cnt == 3'd4);
        wf_pop   = spe & ~busy & (wf_cnt != 3'd0);
        tick     = busy & (dcnt == 12'd1);
        complete = tick & (ecnt == 4'd15);
        rf_push  = complete;
        rf_pop   = spe & rd_spdr & (rf_cnt != 3'd0);

        case ({espr, spr})
            4'b0000: half = 12'd1;
            4'b0001: half = 12'd2;
            4'b0010: half = 12'd4;
            4'b0011: half = 12'd16;
            4'b0100: half = 12'd32;
            4'b0101: half = 12'd8;
            4'b0110: half = 12'd64;
            4'b0111: half = 12'd128;
            4'b1000: half = 12'd256;
            4'b1001: half = 12'd512;
            4'b1010: half = 12'd1024;
            4'b1011: half = 12'd2048;
            default: half = 12'd2048;
        endcase

        spcr_val = {spie, spe, rsv5, 1'b1, cpol, cpha, spr};
        spsr_val = {spif, wcol, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                    (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
        sper_val = {icnt, rsv4, espr};
    end

    assign dat_o  = dat_o_r;
    assign ack_o  = ack;
    assign inta_o = inta;
    assign sck_o  = sck;
    assign mosi_o = mosi;

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spie  <= 1'b0;
            spe   <= 1'b0;
            rsv5  <= 1'b0;
            cpol  <= 1'b0;
            cpha  <= 1'b0;
            spr   <= 2'b00;
            icnt  <= 2'b00;
            rsv4  <= 4'b0000;
            espr  <= 2'b00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            tcnt  <= 2'b00;
            wf_rd <= 2'd0;
            wf_wr <= 2'd0;
            wf_cnt <= 3'd0;
            rf_rd <= 2'd0;
            rf_wr <= 2'd0;
            rf_cnt <= 3'd0;
            busy  <= 1'b0;
            ecnt  <= 4'd0;
            dcnt  <= 12'd0;
            txsh  <= 8'd0;
            rxsh  <= 8'd0;
            sck   <= 1'b0;
            mosi  <= 1'b0;
            ack   <= 1'b0;
            inta  <= 1'b0;
            dat_o_r <= 8'd0;
        end else begin
            ack  <= access;
            inta <= spif & spie;

            // Read access
            if (access && !we_i) begin
                case (adr_i)
                    2'd0: dat_o_r <= spcr_val;
                    2'd1: dat_o_r <= spsr_val;
                    2'd2: dat_o_r <= rf_mem[rf_rd];
                    2'd3: dat_o_r <= sper_val;
                    default: dat_o_r <= 8'd0;
                endcase
            end

            // Write access to configuration / status registers
            if (access && we_i) begin
                case (adr_i)
                    2'd0: begin
                        spie <= dat_i[7];
                        spe  <= dat_i[6];
                        rsv5 <= dat_i[5];
                        cpol <= dat_i[3];
                        cpha <= dat_i[2];
                        spr  <= dat_i[1:0];
                    end
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: begin
                        icnt <= dat_i[7:6];
                        rsv4 <= dat_i[5:2];
                        espr <= dat_i[1:0];
                    end
                    default: ;
                endcase
            end

            if (!spe) begin
                // Core disabled: clear FIFOs, flags, counters, transfer
                wf_rd  <= 2'd0;
                wf_wr  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_rd  <= 2'd0;
                rf_wr  <= 2'd0;
                rf_cnt <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcnt   <= 2'd0;
                busy   <= 1'b0;
                ecnt   <= 4'd0;
                dcnt   <= 12'd0;
                sck    <= 1'b0;
            end else begin
                // Write FIFO
                if (wf_push) begin
                    wf_mem[wf_wr] <= dat_i;
                    wf_wr <= wf_wr + 2'd1;
                end
                if (wf_pop) wf_rd <= wf_rd + 2'd1;
                wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, wf_pop};

                // Read FIFO
                if (rf_push) begin
                    rf_mem[rf_wr] <= {rxsh[6:0], miso_i};
                    rf_wr <= rf_wr + 2'd1;
                end
                if (rf_pop) rf_rd <= rf_rd + 2'd1;
                rf_cnt <= rf_cnt + {2'b00, rf_push} - {2'b00, rf_pop};

                // Write collision
                if (wf_coll) wcol <= 1'b1;

                // Transfer counting for SPIF
                if (complete) begin
                    if (tcnt == icnt) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end

                // SPI engine
                if (!busy) begin
                    sck <= cpol;
                    if (wf_pop) begin
                        busy <= 1'b1;
                        ecnt <= 4'd0;
                        dcnt <= half;
                        if (!cpha) begin
                            mosi <= wf_mem[wf_rd][7];
                            txsh <= {wf_mem[wf_rd][6:0], 1'b0};
                        end else begin
                            txsh <= wf_mem[wf_rd];
                        end
                    end
                end else if (dcnt == 12'd1) begin
                    dcnt <= half;
                    sck  <= ~sck;
                    ecnt <= ecnt + 4'd1;
                    if (!ecnt[0]) begin
                        // leading edge
                        if (cpha) begin
                            mosi <= txsh[7];
                            txsh <= {txsh[6:0], 1'b0};
                        end
                    end else begin
                        // trailing edge
                        if (!cpha) begin
                            mosi <= txsh[7];
                            txsh <= {txsh[6:0], 1'b0};
                        end
                        rxsh <= {rxsh[6:0], miso_i};
                        if (ecnt == 4'd15) busy <= 1'b0;
                    end
                end else begin
                    dcnt <= dcnt - 12'd1;
                end
            end
        end
    end

endmodule
