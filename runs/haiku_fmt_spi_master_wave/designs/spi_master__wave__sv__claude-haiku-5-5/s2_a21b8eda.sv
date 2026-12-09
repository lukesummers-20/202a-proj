module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign dout    = mem[rp];
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) begin
                rp <= rp + 2'd1;
            end
            if (do_push && !do_pop) begin
                cnt <= cnt + 3'd1;
            end else if (do_pop && !do_push) begin
                cnt <= cnt - 3'd1;
            end
        end
    end
endmodule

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
    // Configuration / state registers
    logic       spie, spe, cpol, cpha, rsv_c;
    logic [1:0] spr, espr, icnt;
    logic [3:0] rsv_e;
    logic [1:0] blk;
    logic       busy, sck_r, mosi_r, spif, wcol, ack_r, inta_r;
    logic [3:0] k;
    logic [7:0] txs, rxs, dat_q;
    logic [11:0] div;
    logic [11:0] m1;
    logic       shift_en;
    logic       last;

    // Bus / FIFO signals
    logic       access, is_wr, is_rd;
    logic       wf_push, wf_pop, rf_pop, wcol_set;
    logic [7:0] wf_dout, rf_dout, rdata, rx_byte;
    logic       wf_empty, wf_full, rf_empty, rf_full;

    // Rate divider: half-period in clk cycles minus one
    always_comb begin
        case ({espr, spr})
            4'b0000: m1 = 12'd0;
            4'b0001: m1 = 12'd1;
            4'b0010: m1 = 12'd3;
            4'b0011: m1 = 12'd15;
            4'b0100: m1 = 12'd31;
            4'b0101: m1 = 12'd7;
            4'b0110: m1 = 12'd63;
            4'b0111: m1 = 12'd127;
            4'b1000: m1 = 12'd255;
            4'b1001: m1 = 12'd511;
            4'b1010: m1 = 12'd1023;
            4'b1011: m1 = 12'd2047;
            default: m1 = 12'd2047;
        endcase
    end

    // Bit-edge shift condition: CPHA=0 shifts on odd (trailing) ticks,
    // CPHA=1 shifts on even (leading) ticks after the first.
    always_comb begin
        if (cpha)
            shift_en = (~k[0]) & (k != 4'd0);
        else
            shift_en = k[0];
    end

    always_comb begin
        last = busy & spe & (div == m1) & (k == 4'd15);
    end

    // Bus access and FIFO control
    always_comb begin
        access   = cyc_i & stb_i & ~ack_r;
        is_wr    = access & we_i;
        is_rd    = access & ~we_i;
        wf_push  = is_wr & (adr_i == 2'd2) & spe & ~wf_full;
        wcol_set = is_wr & (adr_i == 2'd2) & spe & wf_full;
        rf_pop   = is_rd & (adr_i == 2'd2);
        wf_pop   = ~busy & spe & ~wf_empty;
        rx_byte  = {rxs[6:0], miso_i};
    end

    always_comb begin
        case (adr_i)
            2'd0: rdata = {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
            2'd1: rdata = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2: rdata = rf_dout;
            default: rdata = {icnt, rsv_e, espr};
        endcase
    end

    spi_fifo u_wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .empty (wf_empty),
        .full  (wf_full)
    );

    spi_fifo u_rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (last),
        .pop   (rf_pop),
        .din   (rx_byte),
        .dout  (rf_dout),
        .empty (rf_empty),
        .full  (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spie   <= 1'b0;
            spe    <= 1'b0;
            cpol   <= 1'b0;
            cpha   <= 1'b0;
            spr    <= 2'd0;
            rsv_c  <= 1'b0;
            espr   <= 2'd0;
            rsv_e  <= 4'd0;
            icnt   <= 2'd0;
            blk    <= 2'd0;
            busy   <= 1'b0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_r  <= 1'b0;
            inta_r <= 1'b0;
            k      <= 4'd0;
            txs    <= 8'd0;
            rxs    <= 8'd0;
            div    <= 12'd0;
            dat_q  <= 8'd0;
        end else begin
            ack_r  <= access;
            inta_r <= spif & spie;
            if (access)
                dat_q <= rdata;

            // Register writes from the bus
            if (is_wr) begin
                case (adr_i)
                    2'd0: begin
                        spie  <= dat_i[7];
                        spe   <= dat_i[6];
                        rsv_c <= dat_i[5];
                        cpol  <= dat_i[3];
                        cpha  <= dat_i[2];
                        spr   <= dat_i[1:0];
                    end
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: begin
                        espr  <= dat_i[1:0];
                        rsv_e <= dat_i[5:2];
                        icnt  <= dat_i[7:6];
                    end
                    default: ;
                endcase
            end
            if (wcol_set)
                wcol <= 1'b1;

            // Core operation
            if (!spe) begin
                busy  <= 1'b0;
                sck_r <= 1'b0;
                div   <= 12'd0;
                k     <= 4'd0;
                blk   <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else if (!busy) begin
                sck_r <= cpol;
                div   <= 12'd0;
                k     <= 4'd0;
                if (wf_pop) begin
                    busy   <= 1'b1;
                    txs    <= {wf_dout[6:0], 1'b0};
                    mosi_r <= wf_dout[7];
                end
            end else if (div == m1) begin
                div   <= 12'd0;
                sck_r <= ~sck_r;
                k     <= k + 4'd1;
                if (k[0])
                    rxs <= rx_byte;
                if (shift_en) begin
                    mosi_r <= txs[7];
                    txs    <= {txs[6:0], 1'b0};
                end
                if (last) begin
                    busy <= 1'b0;
                    if (blk == icnt) begin
                        blk  <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        blk <= blk + 2'd1;
                    end
                end
            end else begin
                div <= div + 12'd1;
            end
        end
    end

    assign dat_o  = dat_q;
    assign ack_o  = ack_r;
    assign inta_o = inta_r;
    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

endmodule
