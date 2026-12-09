module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       push_ok, pop_ok;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign push_ok = push & ~full;
    assign pop_ok  = pop & ~empty;

    always_ff @(posedge clk) begin
        if (push_ok) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (push_ok) wp <= wp + 2'd1;
            if (pop_ok)  rp <= rp + 2'd1;
            if (push_ok && !pop_ok)      cnt <= cnt + 3'd1;
            else if (!push_ok && pop_ok) cnt <= cnt - 3'd1;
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

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic        busy;
    logic [3:0]  ecnt;
    logic [11:0] hcnt;
    logic [7:0]  txsr, rxsr;
    logic [1:0]  bcnt;

    logic        acc, spe, cpol, cpha;
    logic        wr_full, wr_empty, rd_full, rd_empty;
    logic        rf_push, wf_pop, wr_push, rd_pop, edge_ev;
    logic [7:0]  wdout, rdout, rx_byte, rd_mux;
    logic [11:0] half;
    logic [3:0]  code;

    assign acc     = cyc_i & stb_i & ~ack_o;
    assign spe     = spcr[6];
    assign cpol    = spcr[3];
    assign cpha    = spcr[2];
    assign code    = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (code)
            4'd0:    half = 12'd1;
            4'd1:    half = 12'd2;
            4'd2:    half = 12'd4;
            4'd3:    half = 12'd16;
            4'd4:    half = 12'd32;
            4'd5:    half = 12'd8;
            4'd6:    half = 12'd64;
            4'd7:    half = 12'd128;
            4'd8:    half = 12'd256;
            4'd9:    half = 12'd512;
            4'd10:   half = 12'd1024;
            4'd11:   half = 12'd2048;
            default: half = 12'd1;
        endcase
    end

    assign edge_ev = busy & (hcnt == (half - 12'd1));
    assign rf_push = edge_ev & (ecnt == 4'd15);
    assign rx_byte = {rxsr[6:0], miso_i};
    assign wr_push = acc & we_i & (adr_i == 2'd2) & spe;
    assign rd_pop  = acc & ~we_i & (adr_i == 2'd2);
    assign wf_pop  = ~busy & spe;
    assign mosi_o  = txsr[7];
    assign inta_o  = spif & spcr[7];

    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rd_mux = {spif, wcol, 2'b00, wr_full, wr_empty, rd_full, rd_empty};
            2'd2:    rd_mux = rdout;
            default: rd_mux = sper;
        endcase
    end

    spi_fifo4 wfifo (
        .clk   (clk_i),
        .rst_n (rst_i),
        .clr   (~spe),
        .push  (wr_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wdout),
        .full  (wr_full),
        .empty (wr_empty)
    );

    spi_fifo4 rfifo (
        .clk   (clk_i),
        .rst_n (rst_i),
        .clr   (~spe),
        .push  (rf_push),
        .pop   (rd_pop),
        .din   (rx_byte),
        .dout  (rdout),
        .full  (rd_full),
        .empty (rd_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            busy  <= 1'b0;
            ecnt  <= 4'd0;
            hcnt  <= 12'd0;
            txsr  <= 8'd0;
            rxsr  <= 8'd0;
            bcnt  <= 2'd0;
            sck_o <= 1'b0;
            ack_o <= 1'b0;
            dat_o <= 8'd0;
        end else begin
            ack_o <= acc;

            if (acc && we_i && (adr_i == 2'd0)) spcr <= dat_i;
            if (acc && we_i && (adr_i == 2'd3)) sper <= dat_i;
            if (acc && !we_i) dat_o <= rd_mux;

            if (!spe) begin
                busy  <= 1'b0;
                sck_o <= 1'b0;
                ecnt  <= 4'd0;
                hcnt  <= 12'd0;
                txsr  <= 8'd0;
                rxsr  <= 8'd0;
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                // bus flag clears
                if (acc && we_i && (adr_i == 2'd1)) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // write collision
                if (wr_push && wr_full) wcol <= 1'b1;

                // transfer engine
                if (!busy) begin
                    sck_o <= cpol;
                    if (!wr_empty) begin
                        busy <= 1'b1;
                        ecnt <= 4'd0;
                        hcnt <= 12'd0;
                        txsr <= wdout;
                    end
                end else if (hcnt == (half - 12'd1)) begin
                    hcnt  <= 12'd0;
                    sck_o <= ~sck_o;
                    ecnt  <= ecnt + 4'd1;
                    if (ecnt[0]) rxsr <= rx_byte;
                    if (cpha == 1'b0) begin
                        if (ecnt[0] && (ecnt != 4'd15)) txsr <= txsr << 1;
                    end else begin
                        if (!ecnt[0] && (ecnt != 4'd0)) txsr <= txsr << 1;
                    end
                    if (ecnt == 4'd15) begin
                        busy <= 1'b0;
                        if (bcnt == sper[7:6]) begin
                            bcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                    end
                end else begin
                    hcnt <= hcnt + 12'd1;
                end
            end
        end
    end

endmodule
