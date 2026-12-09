module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr_i,
    input  logic       push_i,
    input  logic [7:0] din_i,
    input  logic       pop_i,
    output logic [7:0] dout_o,
    output logic       empty_o,
    output logic       full_o
);
    logic [7:0] mem [0:3];
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    assign empty_o = (cnt == 3'd0);
    assign full_o  = (cnt == 3'd4);
    assign dout_o  = mem[rp];
    assign do_push = push_i & ~full_o;
    assign do_pop  = pop_i & ~empty_o;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) begin
                mem[wp] <= din_i;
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

// ---------------------------------------------------------------------------
// SPI master top level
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

    typedef enum logic [1:0] {S_IDLE, S_SETUP, S_RUN} st_t;

    st_t        state;
    logic [7:0] spcr;
    logic [7:0] sper;
    logic [11:0] cnt;
    logic [11:0] hm1;
    logic [3:0] k;
    logic [7:0] txsh;
    logic [7:0] rxsh;
    logic [1:0] cntb;
    logic       spif;
    logic       wcol;

    logic       spe;
    logic       cpol;
    logic       cpha;
    logic       spie;
    logic [1:0] icnt;

    logic       acc;
    logic       wf_push;
    logic       wf_pop;
    logic       rf_push;
    logic       rf_pop;
    logic [7:0] wf_dout;
    logic [7:0] rf_dout;
    logic       wf_empty;
    logic       wf_full;
    logic       rf_empty;
    logic       rf_full;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];

    assign acc     = cyc_i & stb_i & ~ack_o;
    assign wf_push = acc & we_i & (adr_i == 2'd2) & spe;
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_push = (state == S_RUN) & (cnt == hm1) & (k == 4'd15);
    assign rf_pop  = acc & ~we_i & (adr_i == 2'd2);

    // half-period length minus one, from rate code {ESPR, SPR}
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

    assign mosi_o = txsh[7];
    assign inta_o = spif & spie;

    spi_fifo4 u_wf (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .clr_i  (~spe),
        .push_i (wf_push),
        .din_i  (dat_i),
        .pop_i  (wf_pop),
        .dout_o (wf_dout),
        .empty_o(wf_empty),
        .full_o (wf_full)
    );

    spi_fifo4 u_rf (
        .clk_i  (clk_i),
        .rst_i  (rst_i),
        .clr_i  (~spe),
        .push_i (rf_push),
        .din_i  (rxsh),
        .pop_i  (rf_pop),
        .dout_o (rf_dout),
        .empty_o(rf_empty),
        .full_o (rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            state <= S_IDLE;
            cnt   <= 12'd0;
            k     <= 4'd0;
            txsh  <= 8'h00;
            rxsh  <= 8'h00;
            sck_o <= 1'b0;
            cntb  <= 2'd0;
            spif  <= 1'b0;
            wcol  <= 1'b0;
        end else begin
            ack_o <= acc;

            // ---------------- bus access ----------------
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper;
                        default: ;
                    endcase
                end
            end

            // ---------------- SPDR write collision ----------------
            if (acc && we_i && (adr_i == 2'd2) && spe && wf_full) begin
                wcol <= 1'b1;
            end

            // ---------------- engine ----------------
            if (!spe) begin
                state <= S_IDLE;
                sck_o <= 1'b0;
                cnt   <= 12'd0;
                cntb  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        cnt   <= 12'd0;
                        if (!wf_empty) begin
                            state <= S_SETUP;
                            txsh  <= wf_dout;
                        end
                    end

                    S_SETUP: begin
                        if (cnt == hm1) begin
                            state <= S_RUN;
                            cnt   <= 12'd0;
                            k     <= 4'd0;
                            sck_o <= ~cpol;   // leading edge
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end

                    S_RUN: begin
                        if (cnt == hm1) begin
                            cnt <= 12'd0;
                            if (k == 4'd15) begin
                                // last half period finished: transfer complete
                                state <= S_IDLE;
                                sck_o <= cpol;
                                if (cntb == icnt) begin
                                    cntb <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    cntb <= cntb + 2'd1;
                                end
                            end else begin
                                k     <= k + 4'd1;
                                sck_o <= ~sck_o;
                                if (!k[0]) begin
                                    // entering a trailing edge
                                    rxsh <= {rxsh[6:0], miso_i};
                                    if (!cpha) txsh <= {txsh[6:0], 1'b0};
                                end else begin
                                    // entering a leading edge
                                    if (cpha) txsh <= {txsh[6:0], 1'b0};
                                end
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
