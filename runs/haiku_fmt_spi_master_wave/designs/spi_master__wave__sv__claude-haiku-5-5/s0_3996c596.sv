module spi_fifo (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       push_ok;
    logic       pop_ok;

    assign full    = (cnt == 3'd4);
    assign empty   = (cnt == 3'd0);
    assign push_ok = push & ~full;
    assign pop_ok  = pop & ~empty;
    assign dout    = mem[rp];

    always_ff @(posedge clk_i) begin
        if (push_ok) mem[wp] <= din;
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
            if (push_ok) wp <= wp + 2'd1;
            if (pop_ok)  rp <= rp + 2'd1;
            if (push_ok & ~pop_ok)      cnt <= cnt + 3'd1;
            else if (pop_ok & ~push_ok) cnt <= cnt - 3'd1;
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

    // ---------------- register state ----------------
    logic [1:0] spr;      // SPCR rate low
    logic       cpha;
    logic       cpol;
    logic       rsvA;     // SPCR reserved bit
    logic       spe;
    logic       spie;
    logic [1:0] espr;     // SPER rate high
    logic [3:0] rsvB;     // SPER reserved bits
    logic [1:0] icnt;
    logic       spif;
    logic       wcol;

    // ---------------- engine state ----------------
    logic        busy;
    logic [3:0]  k;
    logic [11:0] hcnt;
    logic [7:0]  tx_sh;
    logic [7:0]  rx_sh;
    logic [1:0]  bcnt;

    // ---------------- FIFO signals ----------------
    logic [7:0] wf_dout;
    logic [7:0] rf_dout;
    logic       wf_full;
    logic       wf_empty;
    logic       rf_full;
    logic       rf_empty;

    // ---------------- combinational control ----------------
    logic        go;
    logic        start;
    logic        done;
    logic        wf_push;
    logic        rf_pop;
    logic        sample_now;
    logic        shift_now;
    logic [7:0]  rx_fin;
    logic [11:0] half_m1;

    function automatic logic [11:0] half_m1_f(input logic [3:0] r);
        case (r)
            4'b0000: half_m1_f = 12'd0;
            4'b0001: half_m1_f = 12'd1;
            4'b0010: half_m1_f = 12'd3;
            4'b0011: half_m1_f = 12'd15;
            4'b0100: half_m1_f = 12'd31;
            4'b0101: half_m1_f = 12'd7;
            4'b0110: half_m1_f = 12'd63;
            4'b0111: half_m1_f = 12'd127;
            4'b1000: half_m1_f = 12'd255;
            4'b1001: half_m1_f = 12'd511;
            4'b1010: half_m1_f = 12'd1023;
            4'b1011: half_m1_f = 12'd2047;
            default: half_m1_f = 12'd0;
        endcase
    endfunction

    assign go         = cyc_i & stb_i & ~ack_o;
    assign half_m1    = half_m1_f({espr, spr});
    assign start      = ~busy & spe & ~wf_empty;
    assign done       = busy & spe & (hcnt == half_m1) & (k == 4'd15);
    assign wf_push    = go & we_i & (adr_i == 2'd2);
    assign rf_pop     = go & ~we_i & (adr_i == 2'd2);
    assign sample_now = cpha ? k[0] : ~k[0];
    assign shift_now  = cpha ? (~k[0] & (k != 4'd0)) : k[0];
    assign rx_fin     = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    assign mosi_o = tx_sh[7];
    assign inta_o = spif & spie;

    spi_fifo u_wf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (wf_push),
        .pop   (start),
        .din   (dat_i),
        .dout  (wf_dout),
        .full  (wf_full),
        .empty (wf_empty)
    );

    spi_fifo u_rf (
        .clk_i (clk_i),
        .rst_i (rst_i),
        .clr   (~spe),
        .push  (done),
        .pop   (rf_pop),
        .din   (rx_fin),
        .dout  (rf_dout),
        .full  (rf_full),
        .empty (rf_empty)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spr    <= 2'd0;
            cpha   <= 1'b0;
            cpol   <= 1'b0;
            rsvA   <= 1'b0;
            spe    <= 1'b0;
            spie   <= 1'b0;
            espr   <= 2'd0;
            rsvB   <= 4'd0;
            icnt   <= 2'd0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
            busy   <= 1'b0;
            k      <= 4'd0;
            hcnt   <= 12'd0;
            tx_sh  <= 8'd0;
            rx_sh  <= 8'd0;
            bcnt   <= 2'd0;
            sck_o  <= 1'b0;
        end else begin
            ack_o <= go;

            // core disabled: clear flags and counters
            if (!spe) begin
                spif <= 1'b0;
                wcol <= 1'b0;
                bcnt <= 2'd0;
            end

            // bus access (executes once per access)
            if (go) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: begin
                            spr  <= dat_i[1:0];
                            cpha <= dat_i[2];
                            cpol <= dat_i[3];
                            rsvA <= dat_i[5];
                            spe  <= dat_i[6];
                            spie <= dat_i[7];
                        end
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wf_full) wcol <= 1'b1;
                        end
                        2'd3: begin
                            espr <= dat_i[1:0];
                            rsvB <= dat_i[5:2];
                            icnt <= dat_i[7:6];
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spie, spe, rsvA, 1'b1, cpol, cpha, spr};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= {icnt, rsvB, espr};
                    endcase
                end
            end

            // transfer engine (listed last so its SPIF set wins)
            if (!spe) begin
                busy <= 1'b0;
                k    <= 4'd0;
                hcnt <= 12'd0;
                sck_o <= 1'b0;
            end else if (!busy) begin
                sck_o <= cpol;
                hcnt  <= 12'd0;
                k     <= 4'd0;
                if (start) begin
                    busy  <= 1'b1;
                    tx_sh <= wf_dout;
                end
            end else if (hcnt == half_m1) begin
                hcnt  <= 12'd0;
                sck_o <= ~sck_o;
                k     <= k + 4'd1;
                if (sample_now) rx_sh <= {rx_sh[6:0], miso_i};
                if (shift_now)  tx_sh <= {tx_sh[6:0], 1'b0};
                if (done) begin
                    busy <= 1'b0;
                    if (bcnt == icnt) begin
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

endmodule
