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
    logic [1:0] rd_p;
    logic [1:0] wr_p;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    always_comb begin
        dout  = mem[rd_p];
        empty = (cnt == 3'd0);
        full  = (cnt == 3'd4);
        do_push = push & ~full;
        do_pop  = pop & ~empty;
    end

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
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (!do_push && do_pop) cnt <= cnt - 3'd1;
        end
    end
endmodule

// ---------------------------------------------------------------------------
// Top level SPI master core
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

    // Configuration / status registers
    logic [1:0] spr;
    logic [1:0] espr;
    logic       cpha;
    logic       cpol;
    logic       rsv_c;
    logic       spe;
    logic       spie;
    logic [3:0] rsv_e;
    logic [1:0] icnt;
    logic       spif;
    logic       wcol;
    logic [1:0] bcnt;

    // Core state
    logic       busy;
    logic [3:0] k;
    logic [10:0] hcnt;
    logic [7:0] txsh;
    logic [7:0] rxsh;

    // Bus / FIFO signals
    logic       acc;
    logic       wempty;
    logic       wfull;
    logic       rempty;
    logic       rfull;
    logic [7:0] wdout;
    logic [7:0] rdout;
    logic [7:0] rd_mux;
    logic       wpush;
    logic       rpop;
    logic       start;

    // Core control signals
    logic [3:0] rc;
    logic [10:0] half_m1;
    logic       edge_last;
    logic       sample_e;
    logic       shift_e;
    logic       tick;
    logic       finish;
    logic [7:0] rx_byte;

    assign acc       = cyc_i & stb_i & ~ack_o;
    assign rc        = {espr, spr};
    assign wpush     = acc & we_i & (adr_i == 2'd2) & spe;
    assign rpop      = acc & ~we_i & (adr_i == 2'd2);
    assign start     = ~busy & spe & ~wempty;
    assign edge_last = (k == 4'd15);
    assign sample_e  = cpha ? k[0] : ~k[0];
    assign shift_e   = cpha ? (~k[0] & (k != 4'd0)) : (k[0] & (k != 4'd15));
    assign tick      = busy & (hcnt == half_m1);
    assign finish    = tick & edge_last;
    assign rx_byte   = cpha ? {rxsh[6:0], miso_i} : rxsh;

    // Half period in clk cycles, minus one, from the rate code {ESPR, SPR}
    always_comb begin
        case (rc)
            4'd0:    half_m1 = 11'd0;
            4'd1:    half_m1 = 11'd1;
            4'd2:    half_m1 = 11'd3;
            4'd3:    half_m1 = 11'd15;
            4'd4:    half_m1 = 11'd31;
            4'd5:    half_m1 = 11'd7;
            4'd6:    half_m1 = 11'd63;
            4'd7:    half_m1 = 11'd127;
            4'd8:    half_m1 = 11'd255;
            4'd9:    half_m1 = 11'd511;
            4'd10:   half_m1 = 11'd1023;
            4'd11:   half_m1 = 11'd2047;
            default: half_m1 = 11'd2047;
        endcase
    end

    // Read data multiplexer
    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
            2'd1:    rd_mux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rd_mux = rdout;
            default: rd_mux = {icnt, rsv_e, espr};
        endcase
    end

    // Interrupt output
    always_comb begin
        inta_o = spif & spie;
    end

    // FIFOs
    spi_fifo u_wfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (wpush),
        .pop   (start),
        .din   (dat_i),
        .dout  (wdout),
        .empty (wempty),
        .full  (wfull)
    );

    spi_fifo u_rfifo (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (finish),
        .pop   (rpop),
        .din   (rx_byte),
        .dout  (rdout),
        .empty (rempty),
        .full  (rfull)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spr    <= 2'd0;
            espr   <= 2'd0;
            cpha   <= 1'b0;
            cpol   <= 1'b0;
            rsv_c  <= 1'b0;
            spe    <= 1'b0;
            spie   <= 1'b0;
            rsv_e  <= 4'd0;
            icnt   <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            bcnt   <= 2'd0;
            busy   <= 1'b0;
            k      <= 4'd0;
            hcnt   <= 11'd0;
            txsh   <= 8'd0;
            rxsh   <= 8'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
        end else begin
            // ---------------- Bus interface ----------------
            ack_o <= acc;
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: begin
                            spr   <= dat_i[1:0];
                            cpha  <= dat_i[2];
                            cpol  <= dat_i[3];
                            rsv_c <= dat_i[5];
                            spe   <= dat_i[6];
                            spie  <= dat_i[7];
                        end
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wfull) wcol <= 1'b1;
                        end
                        2'd3: begin
                            espr  <= dat_i[1:0];
                            rsv_e <= dat_i[5:2];
                            icnt  <= dat_i[7:6];
                        end
                        default: ;
                    endcase
                end
                dat_o <= rd_mux;
            end

            // ---------------- Transfer engine ----------------
            if (busy) begin
                if (hcnt == half_m1) begin
                    hcnt <= 11'd0;
                    sck_o <= ~sck_o;
                    k <= k + 4'd1;
                    if (sample_e) rxsh <= {rxsh[6:0], miso_i};
                    if (shift_e) begin
                        txsh   <= {txsh[6:0], 1'b0};
                        mosi_o <= txsh[6];
                    end
                    if (edge_last) begin
                        busy <= 1'b0;
                        if (bcnt == icnt) begin
                            bcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                    end
                end else begin
                    hcnt <= hcnt + 11'd1;
                end
            end else begin
                sck_o <= spe ? cpol : 1'b0;
                if (start) begin
                    busy   <= 1'b1;
                    k      <= 4'd0;
                    hcnt   <= 11'd0;
                    txsh   <= wdout;
                    mosi_o <= wdout[7];
                end
            end

            // ---------------- Core disable ----------------
            if (!spe) begin
                busy  <= 1'b0;
                sck_o <= 1'b0;
                k     <= 4'd0;
                hcnt  <= 11'd0;
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end
        end
    end

endmodule
