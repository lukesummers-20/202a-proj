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

    typedef enum logic {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcount, rcount;

    // transfer engine
    logic [7:0]  tx, rx;
    logic [11:0] cnt;
    logic [4:0]  ec;
    logic        sck_r;
    logic [1:0]  tcount;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [11:0] hm1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    hm1 = 12'd0;
            4'd1:    hm1 = 12'd1;
            4'd2:    hm1 = 12'd3;
            4'd3:    hm1 = 12'd15;
            4'd4:    hm1 = 12'd31;
            4'd5:    hm1 = 12'd7;
            4'd6:    hm1 = 12'd63;
            4'd7:    hm1 = 12'd127;
            4'd8:    hm1 = 12'd255;
            4'd9:    hm1 = 12'd511;
            4'd10:   hm1 = 12'd1023;
            4'd11:   hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    logic wfull, wempty, rfull, rempty;
    assign wfull  = (wcount == 3'd4);
    assign wempty = (wcount == 3'd0);
    assign rfull  = (rcount == 3'd4);
    assign rempty = (rcount == 3'd0);

    logic acc, wr_spdr, rd_spdr, wpush, wcol_set, load, expire, finish, evt, rpush;
    logic [7:0] rx_new;
    logic [7:0] rdval;

    always_comb begin
        acc      = cyc_i & stb_i & ~ack_o;
        wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
        rd_spdr  = acc & ~we_i & (adr_i == 2'd2) & spe;
        wpush    = wr_spdr & ~wfull;
        wcol_set = wr_spdr & wfull;
        load     = (state == S_IDLE) & spe & ~wempty;
        expire   = (state == S_RUN) & (cnt == hm1);
        finish   = expire & (ec == 5'd16);
        evt      = cpha ? (~ec[0] & (ec != 5'd0)) : ec[0];
        rx_new   = evt ? {rx[6:0], miso_i} : rx;
        rpush    = finish & ~rfull;
        case (adr_i)
            2'd0:    rdval = spcr;
            2'd1:    rdval = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdval = rmem[rrp];
            default: rdval = sper;
        endcase
    end

    assign sck_o  = spe & sck_r;
    assign mosi_o = tx[7];
    assign inta_o = spif & spcr[7];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wwp    <= 2'd0;
            wrp    <= 2'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            wcount <= 3'd0;
            rcount <= 3'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            cnt    <= 12'd0;
            ec     <= 5'd0;
            sck_r  <= 1'b0;
            tcount <= 2'd0;
            state  <= S_IDLE;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= acc;

            if (acc & ~we_i)
                dat_o <= rdval;

            // register writes
            if (acc & we_i) begin
                if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                if (adr_i == 2'd3) sper <= dat_i;
            end

            if (!spe) begin
                wwp    <= 2'd0;
                wrp    <= 2'd0;
                rwp    <= 2'd0;
                rrp    <= 2'd0;
                wcount <= 3'd0;
                rcount <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcount <= 2'd0;
                state  <= S_IDLE;
                sck_r  <= cpol;
                cnt    <= 12'd0;
                ec     <= 5'd0;
            end else begin
                // flags
                if (acc & we_i & (adr_i == 2'd1)) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set) wcol <= 1'b1;

                // write FIFO
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (load) wrp <= wrp + 2'd1;
                case ({wpush, load})
                    2'b10:   wcount <= wcount + 3'd1;
                    2'b01:   wcount <= wcount - 3'd1;
                    default: wcount <= wcount;
                endcase

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx_new;
                    rwp <= rwp + 2'd1;
                end
                if (rd_spdr) rrp <= rrp + 2'd1;
                case ({rpush, rd_spdr})
                    2'b10:   rcount <= rcount + 3'd1;
                    2'b01:   rcount <= rcount - 3'd1;
                    default: rcount <= rcount;
                endcase

                // engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        cnt   <= 12'd0;
                        ec    <= 5'd0;
                        if (load) begin
                            tx    <= wmem[wrp];
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (expire) begin
                            cnt <= 12'd0;
                            if (evt) begin
                                rx <= rx_new;
                                tx <= {tx[6:0], 1'b0};
                            end
                            if (ec == 5'd16) begin
                                state <= S_IDLE;
                                if (tcount == sper[7:6]) begin
                                    tcount <= 2'd0;
                                    spif   <= 1'b1;
                                end else begin
                                    tcount <= tcount + 2'd1;
                                end
                            end else begin
                                sck_r <= ~sck_r;
                                ec    <= ec + 5'd1;
                            end
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
