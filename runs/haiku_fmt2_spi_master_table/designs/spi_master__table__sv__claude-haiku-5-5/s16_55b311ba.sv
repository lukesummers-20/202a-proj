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
    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic        busy, sck_r, mosi_r;
    logic [3:0]  h;
    logic [11:0] hcnt;
    logic [7:0]  tx, rx;
    logic [1:0]  tcnt;

    logic [7:0]  wmem [0:3];
    logic [1:0]  wwp, wrp;
    logic [2:0]  wcnt;

    logic [7:0]  rmem [0:3];
    logic [1:0]  rwp, rrp;
    logic [2:0]  rcnt;

    // ---------------- combinational signals ----------------
    logic        spe, cpol, cpha;
    logic        acc;
    logic        wempty, wfull, rempty, rfull;
    logic [11:0] hfull;
    logic        tick, last;
    logic [7:0]  rx_next;
    logic        wpush, wpop, rpush, rpop;
    logic [7:0]  rd_val;

    function automatic logic [11:0] half_period(input logic [3:0] code);
        case (code)
            4'b0000: half_period = 12'd1;
            4'b0001: half_period = 12'd2;
            4'b0010: half_period = 12'd4;
            4'b0011: half_period = 12'd16;
            4'b0100: half_period = 12'd32;
            4'b0101: half_period = 12'd8;
            4'b0110: half_period = 12'd64;
            4'b0111: half_period = 12'd128;
            4'b1000: half_period = 12'd256;
            4'b1001: half_period = 12'd512;
            4'b1010: half_period = 12'd1024;
            4'b1011: half_period = 12'd2048;
            default: half_period = 12'd1;
        endcase
    endfunction

    always_comb begin
        spe   = spcr[6];
        cpol  = spcr[3];
        cpha  = spcr[2];
        acc   = cyc_i & stb_i & ~ack_o;
        wempty = (wcnt == 3'd0);
        wfull  = (wcnt == 3'd4);
        rempty = (rcnt == 3'd0);
        rfull  = (rcnt == 3'd4);
        hfull  = half_period({sper[1:0], spcr[1:0]});
        tick   = busy & (hcnt == hfull - 12'd1);
        last   = tick & (h == 4'd15);
        rx_next = {rx[6:0], miso_i};
        wpush  = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
        wpop   = ~busy & spe & ~wempty;
        rpush  = last;
        rpop   = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
        case (adr_i)
            2'd0: rd_val = spcr;
            2'd1: rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2: rd_val = rmem[rrp];
            default: rd_val = sper;
        endcase
    end

    always_comb begin
        sck_o  = spe & sck_r;
        mosi_o = cpha ? mosi_r : tx[7];
        inta_o = spif & spcr[7];
    end

    // ---------------- sequential logic ----------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            busy  <= 1'b0;
            sck_r <= 1'b0;
            mosi_r <= 1'b0;
            h     <= 4'd0;
            hcnt  <= 12'd0;
            tx    <= 8'h00;
            rx    <= 8'h00;
            tcnt  <= 2'd0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            wcnt  <= 3'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            rcnt  <= 3'd0;
        end else begin
            // bus acknowledge
            ack_o <= acc;

            // read data
            if (acc & ~we_i)
                dat_o <= rd_val;

            // bus register writes
            if (acc & we_i) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:6], dat_i[5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            // write collision
            if (acc & we_i & (adr_i == 2'd2) & spe & wfull)
                wcol <= 1'b1;

            // write FIFO
            if (wpush) begin
                wmem[wwp] <= dat_i;
                wwp <= wwp + 2'd1;
            end
            if (wpop)
                wrp <= wrp + 2'd1;
            wcnt <= wcnt + {2'b0, wpush} - {2'b0, wpop};

            // read FIFO
            if (rpush) begin
                rmem[rwp] <= rx_next;
                rwp <= rwp + 2'd1;
            end
            if (rpop)
                rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b0, rpush} - {2'b0, rpop};

            // transfer engine
            if (busy) begin
                if (tick) begin
                    hcnt  <= 12'd0;
                    h     <= h + 4'd1;
                    sck_r <= ~sck_r;
                    if (!h[0]) begin
                        mosi_r <= tx[7];          // leading edge
                    end else begin
                        tx <= {tx[6:0], 1'b0};    // trailing edge
                        rx <= rx_next;
                    end
                    if (h == 4'd15) begin
                        busy <= 1'b0;
                        if (tcnt == sper[7:6]) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                end else begin
                    hcnt <= hcnt + 12'd1;
                end
            end else begin
                sck_r <= cpol;
                h     <= 4'd0;
                hcnt  <= 12'd0;
                if (wpop) begin
                    busy <= 1'b1;
                    tx   <= wmem[wrp];
                end
            end

            // disabled state: abandon everything
            if (!spe) begin
                busy  <= 1'b0;
                sck_r <= cpol;
                h     <= 4'd0;
                hcnt  <= 12'd0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                wcnt  <= 3'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                rcnt  <= 3'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= 2'd0;
            end
        end
    end

endmodule
