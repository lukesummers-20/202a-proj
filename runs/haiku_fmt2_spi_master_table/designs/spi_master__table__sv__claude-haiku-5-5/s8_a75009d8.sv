module spi_master_fifo (
    input  logic       clk_i,
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       clr,     // synchronous clear (core disabled)
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] rd_p, wr_p;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;
    assign dout    = mem[rd_p];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wr_p] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rd_p <= 2'd0;
            wr_p <= 2'd0;
            cnt  <= 3'd0;
        end else if (clr) begin
            rd_p <= 2'd0;
            wr_p <= 2'd0;
            cnt  <= 3'd0;
        end else begin
            if (do_push) wr_p <= wr_p + 2'd1;
            if (do_pop)  rd_p <= rd_p + 2'd1;
            cnt <= cnt + {2'b00, do_push} - {2'b00, do_pop};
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
    typedef enum logic [1:0] {S_IDLE, S_ACT, S_GAP} state_t;
    state_t st;

    logic [7:0] spcr;
    logic [7:0] spm;
    logic       spif;
    logic       wcol;
    logic [4:0] hn;
    logic [11:0] hcnt;
    logic [11:0] hm1;
    logic [7:0] txsh;
    logic [7:0] rxsh;
    logic [1:0] xcnt;
    logic [7:0] rd_val;

    logic       spe, cpol, cpha;
    logic [1:0] icnt;
    logic       accept;
    logic       tick;

    logic [7:0] tx_dout, rx_dout;
    logic       tx_full, tx_empty, rx_full, rx_empty;
    logic       tx_push, tx_pop, rx_push, rx_pop;

    assign spe   = spcr[6];
    assign cpol  = spcr[3];
    assign cpha  = spcr[2];
    assign icnt  = spm[7:6];
    assign accept = cyc_i & stb_i & ~ack_o;
    assign tick   = (hcnt == hm1);
    assign inta_o = spif & spcr[7];

    always_comb begin
        case ({spm[1:0], spcr[1:0]})
            4'b0000: hm1 = 12'd0;
            4'b0001: hm1 = 12'd1;
            4'b0010: hm1 = 12'd3;
            4'b0011: hm1 = 12'd15;
            4'b0100: hm1 = 12'd31;
            4'b0101: hm1 = 12'd7;
            4'b0110: hm1 = 12'd63;
            4'b0111: hm1 = 12'd127;
            4'b1000: hm1 = 12'd255;
            4'b1001: hm1 = 12'd511;
            4'b1010: hm1 = 12'd1023;
            4'b1011: hm1 = 12'd2047;
            default: hm1 = 12'd0;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0: rd_val = spcr;
            2'd1: rd_val = {spif, wcol, 2'b00, tx_full, tx_empty, rx_full, rx_empty};
            2'd2: rd_val = rx_dout;
            default: rd_val = spm;
        endcase
    end

    assign tx_push = accept & we_i & (adr_i == 2'd2) & spe & ~tx_full;
    assign tx_pop  = (st == S_IDLE) & spe & ~tx_empty;
    assign rx_push = (st == S_GAP) & tick;
    assign rx_pop  = accept & ~we_i & (adr_i == 2'd2) & ~rx_empty;

    spi_master_fifo u_txfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (tx_push),
        .pop   (tx_pop),
        .din   (dat_i),
        .dout  (tx_dout),
        .full  (tx_full),
        .empty (tx_empty)
    );

    spi_master_fifo u_rxfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (rx_push),
        .pop   (rx_pop),
        .din   (rxsh),
        .dout  (rx_dout),
        .full  (rx_full),
        .empty (rx_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            spm    <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            st     <= S_IDLE;
            hn     <= 5'd0;
            hcnt   <= 12'd0;
            txsh   <= 8'h00;
            rxsh   <= 8'h00;
            xcnt   <= 2'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= accept;

            // ---- bus access ----
            if (accept) begin
                dat_o <= rd_val;
                case (adr_i)
                    2'd0: if (we_i) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: if (we_i) begin
                              if (dat_i[7]) spif <= 1'b0;
                              if (dat_i[6]) wcol <= 1'b0;
                          end
                    2'd2: if (we_i && spe && tx_full) wcol <= 1'b1;
                    2'd3: if (we_i) spm <= dat_i;
                    default: ;
                endcase
            end

            // ---- transfer engine ----
            if (!spe) begin
                st    <= S_IDLE;
                hn    <= 5'd0;
                hcnt  <= 12'd0;
                sck_o <= 1'b0;
                xcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                case (st)
                    S_IDLE: begin
                        hcnt  <= 12'd0;
                        hn    <= 5'd0;
                        sck_o <= cpol;
                        if (!tx_empty) begin
                            txsh   <= tx_dout;
                            mosi_o <= tx_dout[7];
                            st     <= S_ACT;
                        end
                    end
                    S_ACT: begin
                        if (tick) begin
                            hcnt  <= 12'd0;
                            hn    <= hn + 5'd1;
                            sck_o <= ~sck_o;
                            if (!hn[0]) begin
                                // leading edge
                                if (cpha) mosi_o <= txsh[7];
                            end else begin
                                // trailing edge
                                rxsh <= {rxsh[6:0], miso_i};
                                txsh <= {txsh[6:0], 1'b0};
                                if (!cpha) mosi_o <= txsh[6];
                            end
                            if (hn == 5'd15) st <= S_GAP;
                        end else begin
                            hcnt <= hcnt + 12'd1;
                        end
                    end
                    S_GAP: begin
                        if (tick) begin
                            hcnt <= 12'd0;
                            st   <= S_IDLE;
                            if (xcnt == icnt) begin
                                spif <= 1'b1;
                                xcnt <= 2'd0;
                            end else begin
                                xcnt <= xcnt + 2'd1;
                            end
                        end else begin
                            hcnt <= hcnt + 12'd1;
                        end
                    end
                    default: st <= S_IDLE;
                endcase
            end
        end
    end
endmodule
