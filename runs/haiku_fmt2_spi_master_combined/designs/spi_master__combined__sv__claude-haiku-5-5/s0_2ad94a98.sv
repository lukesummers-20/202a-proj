module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       clr,     // synchronous clear (priority over push/pop)
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,    // head of queue (valid when !empty)
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign full     = (cnt == 3'd4);
    assign empty    = (cnt == 3'd0);
    assign do_push  = push & ~full;
    assign do_pop   = pop & ~empty;
    assign dout     = mem[rp];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din;
    end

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
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop && !do_push) cnt <= cnt - 3'd1;
        end
    end
endmodule

// ---------------------------------------------------------------------------
// SPI master
// ---------------------------------------------------------------------------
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
    logic [7:0] spcr;     // address 0
    logic [7:0] sper;     // address 3
    logic       spif;
    logic       wcol;

    typedef enum logic [1:0] {S_IDLE, S_SETUP, S_RUN, S_GAP} st_t;
    st_t        st;
    logic [3:0] hk;       // index of current half period
    logic [3:0] n;        // next half-period index
    logic [11:0] cnt;     // clk countdown within a half period
    logic [7:0] txs;      // shift register for transmit (txs[7] = bit on mosi)
    logic [7:0] rxs;      // shift register for receive
    logic       sck_r;    // internal sck level
    logic [1:0] bcnt;     // transfers completed within current block

    logic       cpol;
    logic       cpha;
    logic [11:0] hm1;     // half period minus one

    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign n    = hk + 4'd1;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 12'd0;     // period 2
            4'b0001: hm1 = 12'd1;     // period 4
            4'b0010: hm1 = 12'd3;     // period 8
            4'b0011: hm1 = 12'd15;    // period 32
            4'b0100: hm1 = 12'd31;    // period 64
            4'b0101: hm1 = 12'd7;     // period 16
            4'b0110: hm1 = 12'd63;    // period 128
            4'b0111: hm1 = 12'd127;   // period 256
            4'b1000: hm1 = 12'd255;   // period 512
            4'b1001: hm1 = 12'd511;   // period 1024
            4'b1010: hm1 = 12'd1023;  // period 2048
            4'b1011: hm1 = 12'd2047;  // period 4096
            default: hm1 = 12'd0;
        endcase
    end

    // ------------------------------------------------------------------
    // Bus access
    // ------------------------------------------------------------------
    logic acc;
    assign acc = cyc_i & stb_i & ~ack_o;

    // ------------------------------------------------------------------
    // FIFO control
    // ------------------------------------------------------------------
    logic       wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0] rf_dout;

    assign wf_push = acc & we_i & (adr_i == 2'd2) & spcr[6] & ~wf_full;
    assign wf_pop  = (st == S_IDLE) & spcr[6] & ~wf_empty;
    assign rf_push = (st == S_GAP) & spcr[6] & (cnt == 12'd0);
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rf_empty;

    spi_fifo4 u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spcr[6]),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .full  (wf_full),
        .empty (wf_empty)
    );

    spi_fifo4 u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spcr[6]),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rxs),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    // sck is forced to 0 whenever the core is disabled
    assign sck_o = spcr[6] & sck_r;

    // ------------------------------------------------------------------
    // Main sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            mosi_o <= 1'b0;
            st     <= S_IDLE;
            hk     <= 4'd0;
            cnt    <= 12'd0;
            txs    <= 8'd0;
            rxs    <= 8'd0;
            sck_r  <= 1'b0;
            bcnt   <= 2'd0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            // ---------------- bus accesses ----------------
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spcr[6] && wf_full) wcol <= 1'b1;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr;
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper;
                        default: dat_o <= 8'h00;
                    endcase
                end
            end

            // ---------------- SPI engine ----------------
            if (!spcr[6]) begin
                // disabled: abandon everything
                st    <= S_IDLE;
                sck_r <= spcr[3];
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                case (st)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (wf_pop) begin
                            txs    <= wf_dout;
                            mosi_o <= wf_dout[7];
                            st     <= S_SETUP;
                        end
                    end

                    S_SETUP: begin
                        sck_r <= ~cpol;             // leading edge
                        cnt   <= hm1;
                        hk    <= 4'd0;
                        if (!cpha) rxs <= {rxs[6:0], miso_i};
                        st    <= S_RUN;
                    end

                    S_RUN: begin
                        if (cnt != 12'd0) begin
                            cnt <= cnt - 12'd1;
                        end else begin
                            hk    <= n;
                            sck_r <= n[0] ? cpol : ~cpol;
                            cnt   <= hm1;
                            // sampling of miso
                            if (cpha ? n[0] : ~n[0])
                                rxs <= {rxs[6:0], miso_i};
                            // change of mosi
                            if (cpha ? ~n[0] : (n[0] && (n != 4'd15))) begin
                                txs    <= {txs[6:0], 1'b0};
                                mosi_o <= txs[6];
                            end
                            if (n == 4'd15) st <= S_GAP;
                        end
                    end

                    S_GAP: begin
                        if (cnt != 12'd0) begin
                            cnt <= cnt - 12'd1;
                        end else begin
                            st <= S_IDLE;
                            // byte is pushed to read FIFO via rf_push here
                            if (bcnt == sper[7:6]) begin
                                bcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                bcnt <= bcnt + 2'd1;
                            end
                        end
                    end

                    default: st <= S_IDLE;
                endcase
            end
        end
    end

endmodule
