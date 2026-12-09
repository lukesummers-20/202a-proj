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
    // Registers and state
    // ------------------------------------------------------------------
    logic [7:0] spcr;
    logic [7:0] sper;
    logic       spif;
    logic       wcol;
    logic [1:0] bcnt;

    logic       busy;
    logic [3:0] k;           // edge index within a byte (0..15)
    logic [10:0] cnt;        // clk cycles within a half period
    logic [7:0] txsh;
    logic [7:0] rxsh;
    logic       sck_q;

    logic [7:0] wmem [0:3];
    logic [1:0] wwp, wrp;
    logic [2:0] wcnt;

    logic [7:0] rmem [0:3];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    // ------------------------------------------------------------------
    // Derived signals
    // ------------------------------------------------------------------
    logic       spe;
    logic       cpol;
    logic       cpha;
    logic [3:0] code;
    logic [10:0] half_m1;
    logic       tog;
    logic       last;
    logic       sample;
    logic       shift;
    logic       acc;
    logic       wfull;
    logic       wempty;
    logic       rffull;
    logic       rfempty;
    logic       wpop;
    logic       push_w;
    logic       wcol_set;
    logic       rd_pop;
    logic [7:0] rx_next;
    logic [7:0] rmux;

    assign spe     = spcr[6];
    assign cpol    = spcr[3];
    assign cpha    = spcr[2];
    assign code    = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (code)
            4'b0000: half_m1 = 11'd0;
            4'b0001: half_m1 = 11'd1;
            4'b0010: half_m1 = 11'd3;
            4'b0011: half_m1 = 11'd15;
            4'b0100: half_m1 = 11'd31;
            4'b0101: half_m1 = 11'd7;
            4'b0110: half_m1 = 11'd63;
            4'b0111: half_m1 = 11'd127;
            4'b1000: half_m1 = 11'd255;
            4'b1001: half_m1 = 11'd511;
            4'b1010: half_m1 = 11'd1023;
            4'b1011: half_m1 = 11'd2047;
            default: half_m1 = 11'd0;
        endcase
    end

    assign tog     = busy && (cnt == half_m1);
    assign last    = tog && (k == 4'd15);
    assign sample  = tog && (k[0] == cpha);
    assign shift   = tog && (k[0] != cpha) && !(cpha && (k == 4'd0));

    assign acc     = cyc_i & stb_i & ~ack_o;

    assign wfull   = (wcnt == 3'd4);
    assign wempty  = (wcnt == 3'd0);
    assign rffull  = (rcnt == 3'd4);
    assign rfempty = (rcnt == 3'd0);

    assign wpop     = !busy && spe && !wempty;
    assign push_w   = acc && we_i && (adr_i == 2'd2) && spe && !wfull;
    assign wcol_set = acc && we_i && (adr_i == 2'd2) && spe && wfull;
    assign rd_pop   = acc && !we_i && (adr_i == 2'd2);

    assign rx_next = cpha ? {rxsh[6:0], miso_i} : rxsh;

    always_comb begin
        case (adr_i)
            2'd0:    rmux = spcr | 8'h10;
            2'd1:    rmux = {spif, wcol, 2'b00, wfull, wempty, rffull, rfempty};
            2'd2:    rmux = rmem[rrp];
            default: rmux = sper;
        endcase
    end

    assign mosi_o = txsh[7];

    // ------------------------------------------------------------------
    // Control: bus registers, SPI core, flags
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            sck_q  <= 1'b0;
            busy   <= 1'b0;
            k      <= 4'd0;
            cnt    <= 11'd0;
            txsh   <= 8'h00;
            rxsh   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            bcnt   <= 2'd0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            if (acc) begin
                if (!we_i) dat_o <= rmux;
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
                end
            end

            if (!spe) begin
                busy  <= 1'b0;
                sck_q <= 1'b0;
                cnt   <= 11'd0;
                k     <= 4'd0;
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                if (wcol_set) wcol <= 1'b1;

                if (!busy) begin
                    sck_q <= cpol;
                    if (wpop) begin
                        busy <= 1'b1;
                        k    <= 4'd0;
                        cnt  <= 11'd0;
                        txsh <= wmem[wrp];
                    end
                end else begin
                    if (tog) begin
                        cnt   <= 11'd0;
                        sck_q <= ~sck_q;
                        k     <= k + 4'd1;
                        if (sample) rxsh <= {rxsh[6:0], miso_i};
                        if (shift)  txsh <= {txsh[6:0], 1'b0};
                        if (last) begin
                            busy <= 1'b0;
                            if (bcnt == sper[7:6]) begin
                                spif <= 1'b1;
                                bcnt <= 2'd0;
                            end else begin
                                bcnt <= bcnt + 2'd1;
                            end
                        end
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
            end
        end
    end

    assign sck_o = sck_q;

    // ------------------------------------------------------------------
    // Write FIFO (bus pushes, core pops)
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wwp  <= 2'd0;
            wrp  <= 2'd0;
            wcnt <= 3'd0;
        end else if (!spe) begin
            wwp  <= 2'd0;
            wrp  <= 2'd0;
            wcnt <= 3'd0;
        end else begin
            if (push_w) begin
                wmem[wwp] <= dat_i;
                wwp <= wwp + 2'd1;
            end
            if (wpop) wrp <= wrp + 2'd1;
            wcnt <= wcnt + {2'b00, push_w} - {2'b00, wpop};
        end
    end

    // ------------------------------------------------------------------
    // Read FIFO (core pushes, bus pops)
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rwp  <= 2'd0;
            rrp  <= 2'd0;
            rcnt <= 3'd0;
        end else if (!spe) begin
            rwp  <= 2'd0;
            rrp  <= 2'd0;
            rcnt <= 3'd0;
        end else begin
            if (last) begin
                rmem[rwp] <= rx_next;
                rwp <= rwp + 2'd1;
            end
            if (rd_pop) rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b00, last} - {2'b00, rd_pop};
        end
    end

endmodule
