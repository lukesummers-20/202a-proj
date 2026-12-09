module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic [7:0] din,
    input  logic       we,
    input  logic       re,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    logic do_wr, do_rd;
    always_comb begin
        do_wr = we & ~full;
        do_rd = re & ~empty;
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
            if (do_wr) wp <= wp + 2'd1;
            if (do_rd) rp <= rp + 2'd1;
            case ({do_wr, do_rd})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (!clr && do_wr) mem[wp] <= din;
    end

    always_comb begin
        dout  = mem[rp];
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);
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

    typedef enum logic [2:0] {
        S_IDLE = 3'd0,
        S_LEAD = 3'd1,
        S_HIGH = 3'd2,
        S_LOW  = 3'd3,
        S_DONE = 3'd4
    } state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic [7:0] spsr;
    logic       spif, wcol;

    logic wb_acc, wb_do;
    logic wfwe, wfre, rfwe, rfre, wfov, wr_spsr;
    logic [7:0] wfdout, rfdout;
    logic wffull, wfempty, rffull, rfempty;

    logic [7:0] txreg, rxreg;
    logic [2:0] bcnt;
    logic [11:0] cnt;
    logic [11:0] hreload;
    logic sck_r;
    logic [1:0] tcnt;
    logic tirq;

    // decode
    logic spie, spe, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] rate;

    always_comb begin
        spie = spcr[7];
        spe  = spcr[6];
        cpol = spcr[3];
        cpha = spcr[2];
        icnt = sper[7:6];
        rate = {sper[1:0], spcr[1:0]};
    end

    // half period reload (half period - 1)
    always_comb begin
        case (rate)
            4'b0000: hreload = 12'd0;     // 2
            4'b0001: hreload = 12'd1;     // 4
            4'b0010: hreload = 12'd3;     // 8
            4'b0011: hreload = 12'd15;    // 32
            4'b0100: hreload = 12'd31;    // 64
            4'b0101: hreload = 12'd7;     // 16
            4'b0110: hreload = 12'd63;    // 128
            4'b0111: hreload = 12'd127;   // 256
            4'b1000: hreload = 12'd255;   // 512
            4'b1001: hreload = 12'd511;   // 1024
            4'b1010: hreload = 12'd1023;  // 2048
            4'b1011: hreload = 12'd2047;  // 4096
            default: hreload = 12'd2047;
        endcase
    end

    // bus
    always_comb begin
        wb_acc  = cyc_i & stb_i;
        wb_do   = wb_acc & ack_o;
        wfwe    = wb_do & we_i & (adr_i == 2'b10) & spe;
        wfov    = wfwe & wffull;
        rfre    = wb_do & ~we_i & (adr_i == 2'b10);
        wr_spsr = wb_do & we_i & (adr_i == 2'b01);
        tirq    = rfwe & (tcnt == 2'd0);
        spsr    = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_o <= 1'b0;
        else        ack_o <= wb_acc & ~ack_o;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;
            sper <= 8'h00;
        end else if (wb_do & we_i) begin
            if (adr_i == 2'b00) spcr <= dat_i | 8'h10;
            if (adr_i == 2'b11) sper <= dat_i;
        end
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o <= 8'h00;
        else begin
            case (adr_i)
                2'b00: dat_o <= spcr;
                2'b01: dat_o <= spsr;
                2'b10: dat_o <= rfdout;
                2'b11: dat_o <= sper;
            endcase
        end
    end

    // status flags
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif   <= 1'b0;
            wcol   <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            if (!spe) begin
                spif <= 1'b0;
                wcol <= 1'b0;
            end else begin
                spif <= (tirq | spif) & ~(wr_spsr & dat_i[7]);
                wcol <= (wfov | wcol) & ~(wr_spsr & dat_i[6]);
            end
            inta_o <= spif & spie;
        end
    end

    // transfer counter
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)       tcnt <= 2'd0;
        else if (!spe)    tcnt <= icnt;
        else if (rfwe) begin
            if (tcnt != 2'd0) tcnt <= tcnt - 2'd1;
            else              tcnt <= icnt;
        end
    end

    // FIFOs
    spi_fifo4 u_wfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .din(dat_i), .we(wfwe), .re(wfre),
        .dout(wfdout), .full(wffull), .empty(wfempty)
    );

    spi_fifo4 u_rfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .din(rxreg), .we(rfwe), .re(rfre),
        .dout(rfdout), .full(rffull), .empty(rfempty)
    );

    // transfer state machine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            cnt   <= 12'd0;
            bcnt  <= 3'd0;
            txreg <= 8'h00;
            rxreg <= 8'h00;
            wfre  <= 1'b0;
            rfwe  <= 1'b0;
            sck_r <= 1'b0;
        end else if (!spe) begin
            state <= S_IDLE;
            cnt   <= 12'd0;
            wfre  <= 1'b0;
            rfwe  <= 1'b0;
            sck_r <= cpol;
        end else begin
            wfre <= 1'b0;
            rfwe <= 1'b0;
            case (state)
                S_IDLE: begin
                    sck_r <= cpol;
                    cnt   <= hreload;
                    if (!wfempty && !wfre) begin
                        txreg <= wfdout;
                        wfre  <= 1'b1;
                        bcnt  <= 3'd7;
                        if (cpha) begin
                            sck_r <= ~cpol;
                            state <= S_HIGH;
                        end else begin
                            state <= S_LEAD;
                        end
                    end
                end
                S_LEAD: begin
                    if (cnt == 12'd0) begin
                        sck_r <= ~cpol;
                        cnt   <= hreload;
                        state <= S_HIGH;
                    end else cnt <= cnt - 12'd1;
                end
                S_HIGH: begin
                    if (cnt == 12'd0) begin
                        sck_r <= cpol;
                        rxreg <= {rxreg[6:0], miso_i};
                        cnt   <= hreload;
                        if (bcnt == 3'd0) begin
                            rfwe  <= 1'b1;
                            state <= S_DONE;
                        end else begin
                            bcnt <= bcnt - 3'd1;
                            if (!cpha) txreg <= {txreg[6:0], 1'b0};
                            state <= S_LOW;
                        end
                    end else cnt <= cnt - 12'd1;
                end
                S_LOW: begin
                    if (cnt == 12'd0) begin
                        sck_r <= ~cpol;
                        if (cpha) txreg <= {txreg[6:0], 1'b0};
                        cnt   <= hreload;
                        state <= S_HIGH;
                    end else cnt <= cnt - 12'd1;
                end
                S_DONE: begin
                    sck_r <= cpol;
                    if (cnt == 12'd0) state <= S_IDLE;
                    else              cnt <= cnt - 12'd1;
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    always_comb begin
        sck_o  = spe & ((state == S_IDLE) ? cpol : sck_r);
        mosi_o = txreg[7];
    end

endmodule
