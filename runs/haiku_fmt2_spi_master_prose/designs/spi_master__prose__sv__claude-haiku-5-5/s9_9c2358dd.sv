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
    logic [7:0] spcr;      // control register, reset 0x10
    logic [7:0] sper;      // extension register, reset 0x00
    logic       spif;
    logic       wcol;

    logic       spe;
    logic       cpol;
    logic       cpha;
    logic [1:0] spr;
    logic [1:0] espr;
    logic [1:0] icnt;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spr  = spcr[1:0];
    assign espr = sper[1:0];
    assign icnt = sper[7:6];

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    // Engine state
    logic        busy;
    logic [11:0] hcnt;
    logic [3:0]  ecnt;
    logic [1:0]  bcnt;
    logic [7:0]  txb;
    logic [7:0]  rx_sh;

    // ------------------------------------------------------------------
    // Combinational control
    // ------------------------------------------------------------------
    logic acc;
    logic is_spcr_w, is_spsr_w, is_sper_w, is_spdr_w, is_spdr_r;
    logic spe_next;
    logic wpush, wcol_set, rpop;
    logic start, rpush;
    logic [11:0] hmax;
    logic [2:0]  kidx;
    logic [7:0]  rx_fin;
    logic [7:0]  rd_mux;
    logic        hit_end;

    assign acc        = cyc_i && stb_i && !ack_o;
    assign is_spcr_w  = acc &&  we_i && (adr_i == 2'd0);
    assign is_spsr_w  = acc &&  we_i && (adr_i == 2'd1);
    assign is_spdr_w  = acc &&  we_i && (adr_i == 2'd2);
    assign is_sper_w  = acc &&  we_i && (adr_i == 2'd3);
    assign is_spdr_r  = acc && !we_i && (adr_i == 2'd2);

    assign spe_next  = is_spcr_w ? dat_i[6] : spe;

    assign wpush     = is_spdr_w && spe && (wcnt != 3'd4);
    assign wcol_set  = is_spdr_w && spe && (wcnt == 3'd4);
    assign rpop      = is_spdr_r && (rcnt != 3'd0);

    assign start     = !busy && (wcnt != 3'd0);
    assign hit_end   = (hcnt == hmax);
    assign rpush     = busy && hit_end && (ecnt == 4'd15);

    // Half-period (clk cycles per half sck period minus one)
    always_comb begin
        case ({espr, spr})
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
            default: hmax = 12'd2047;
        endcase
    end

    // Presented bit index: CPHA=1 at even edges j -> j/2, CPHA=0 at odd edges j -> (j+1)/2
    assign kidx = cpha ? ecnt[3:1] : (ecnt[3:1] + 3'd1);

    // Final received byte at last edge
    assign rx_fin = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    // Read multiplexer
    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = spcr;
            2'd1:    rd_mux = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                               (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2:    rd_mux = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
            default: rd_mux = sper;
        endcase
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            ack_o   <= 1'b0;
            inta_o  <= 1'b0;
            dat_o   <= 8'h00;
            sck_o   <= 1'b0;
            mosi_o  <= 1'b0;
            busy    <= 1'b0;
            hcnt    <= 12'd0;
            ecnt    <= 4'd0;
            bcnt    <= 2'd0;
            txb     <= 8'h00;
            rx_sh   <= 8'h00;
            wwp     <= 2'd0;
            wrp     <= 2'd0;
            rwp     <= 2'd0;
            rrp     <= 2'd0;
            wcnt    <= 3'd0;
            rcnt    <= 3'd0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            if (acc) dat_o <= rd_mux;

            if (is_spcr_w) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (is_sper_w) sper <= dat_i;

            if (!spe_next) begin
                // Disabled: abandon everything
                busy  <= 1'b0;
                sck_o <= 1'b0;
                hcnt  <= 12'd0;
                ecnt  <= 4'd0;
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                wcnt  <= 3'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                rcnt  <= 3'd0;
            end else begin
                // Status flag handling from bus
                if (is_spsr_w && dat_i[7]) spif <= 1'b0;
                if (is_spsr_w && dat_i[6]) wcol <= 1'b0;
                if (wcol_set)              wcol <= 1'b1;

                // Write FIFO push from bus
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp       <= wwp + 2'd1;
                end
                case ({wpush, start})
                    2'b10:   wcnt <= wcnt + 3'd1;
                    2'b01:   wcnt <= wcnt - 3'd1;
                    default: wcnt <= wcnt;
                endcase

                // Read FIFO pop from bus
                if (rpop) rrp <= rrp + 2'd1;
                case ({rpush, rpop})
                    2'b10:   rcnt <= rcnt + 3'd1;
                    2'b01:   rcnt <= rcnt - 3'd1;
                    default: rcnt <= rcnt;
                endcase

                // Transfer engine
                if (!busy) begin
                    sck_o <= cpol;
                    if (start) begin
                        busy   <= 1'b1;
                        ecnt   <= 4'd0;
                        hcnt   <= 12'd0;
                        txb    <= wmem[wrp];
                        mosi_o <= wmem[wrp][7];
                        wrp    <= wrp + 2'd1;
                    end
                end else if (hit_end) begin
                    hcnt  <= 12'd0;
                    sck_o <= ~sck_o;
                    ecnt  <= ecnt + 4'd1;

                    // Sample MISO
                    if (ecnt[0] == cpha)
                        rx_sh <= {rx_sh[6:0], miso_i};

                    // Present MOSI bit
                    if ((ecnt[0] != cpha) && (ecnt != 4'd15))
                        mosi_o <= txb[3'd7 - kidx];

                    if (ecnt == 4'd15) begin
                        busy <= 1'b0;
                        if (bcnt == icnt) begin
                            bcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                        // Push received byte into read FIFO
                        rmem[rwp] <= rx_fin;
                        rwp       <= rwp + 2'd1;
                    end
                end else begin
                    hcnt <= hcnt + 12'd1;
                end
            end
        end
    end

endmodule
