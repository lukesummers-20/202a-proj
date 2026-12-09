module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       flush,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] rp;
    logic [1:0] wp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign dout    = mem[rp];
    assign do_push = push && !full;
    assign do_pop  = pop && !empty;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else if (flush) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (do_pop) begin
                rp <= rp + 2'd1;
            end
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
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

    typedef enum logic [1:0] {S_IDLE, S_BUSY, S_FIN} state_t;
    state_t st;

    logic [7:0]  spcr_q;
    logic [7:0]  sper_q;
    logic        spif;
    logic        wcol;
    logic [1:0]  bcnt;
    logic [11:0] cnt;
    logic [11:0] half;
    logic [11:0] hm1;
    logic [3:0]  h;
    logic [7:0]  txsh;
    logic [7:0]  rxsh;

    logic        accept;
    logic        spe_nxt;
    logic        spe;
    logic        cpol;
    logic        cpha;
    logic        spie;
    logic        samp_ev;
    logic        shft_ev;

    logic [7:0]  wf_dout;
    logic [7:0]  rf_dout;
    logic [7:0]  rd_val;
    logic        wf_full;
    logic        wf_empty;
    logic        rf_full;
    logic        rf_empty;
    logic        wf_pop;
    logic        wf_push;
    logic        rf_push;
    logic        rf_pop;

    assign accept  = cyc_i && stb_i && !ack_o;
    assign spe     = spcr_q[6];
    assign cpol    = spcr_q[3];
    assign cpha    = spcr_q[2];
    assign spie    = spcr_q[7];
    assign spe_nxt = (accept && we_i && (adr_i == 2'd0)) ? dat_i[6] : spcr_q[6];

    assign wf_push = accept && we_i && (adr_i == 2'd2) && spe;
    assign wf_pop  = (st == S_IDLE) && spe && !wf_empty;
    assign rf_push = (st == S_FIN);
    assign rf_pop  = accept && !we_i && (adr_i == 2'd2);

    assign samp_ev = cpha ? h[0] : !h[0];
    assign shft_ev = cpha ? (!h[0] && (h != 4'd0)) : h[0];

    always_comb begin
        case ({sper_q[1:0], spcr_q[1:0]})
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
            default: half = 12'd1;
        endcase
    end

    assign hm1 = half - 12'd1;

    always_comb begin
        case (adr_i)
            2'd0:    rd_val = {spcr_q[7:5], 1'b1, spcr_q[3:0]};
            2'd1:    rd_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_val = rf_dout;
            default: rd_val = sper_q;
        endcase
    end

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .flush (!spe_nxt),
        .push  (wf_push),
        .pop   (wf_pop),
        .din   (dat_i),
        .dout  (wf_dout),
        .full  (wf_full),
        .empty (wf_empty)
    );

    spi_fifo u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .flush (!spe_nxt),
        .push  (rf_push),
        .pop   (rf_pop),
        .din   (rxsh),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
            spcr_q <= 8'h10;
            sper_q <= 8'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            bcnt   <= 2'd0;
            inta_o <= 1'b0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            st     <= S_IDLE;
            cnt    <= 12'd0;
            h      <= 4'd0;
            txsh   <= 8'd0;
            rxsh   <= 8'd0;
        end else begin
            // ---------------- bus interface ----------------
            ack_o  <= accept;
            inta_o <= spif && spie;

            if (accept) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr_q <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wf_full) wcol <= 1'b1;
                        end
                        2'd3: sper_q <= dat_i;
                        default: ;
                    endcase
                end else begin
                    dat_o <= rd_val;
                end
            end

            // ---------------- SPI engine ----------------
            if (!spe_nxt) begin
                st   <= S_IDLE;
                sck_o <= 1'b0;
                cnt  <= 12'd0;
                h    <= 4'd0;
                bcnt <= 2'd0;
                spif <= 1'b0;
                wcol <= 1'b0;
            end else begin
                case (st)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (!wf_empty) begin
                            st   <= S_BUSY;
                            cnt  <= 12'd0;
                            h    <= 4'd0;
                            txsh <= wf_dout;
                            mosi_o <= wf_dout[7];
                        end
                    end

                    S_BUSY: begin
                        if (cnt == hm1) begin
                            cnt   <= 12'd0;
                            sck_o <= ~sck_o;
                            if (samp_ev) begin
                                rxsh <= {rxsh[6:0], miso_i};
                            end
                            if (shft_ev) begin
                                txsh   <= txsh << 1;
                                mosi_o <= txsh[6];
                            end
                            if (h == 4'd15) begin
                                st <= S_FIN;
                            end else begin
                                h <= h + 4'd1;
                            end
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end

                    S_FIN: begin
                        st <= S_IDLE;
                        if (bcnt == sper_q[7:6]) begin
                            bcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                    end

                    default: st <= S_IDLE;
                endcase
            end
        end
    end

endmodule
