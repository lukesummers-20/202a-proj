module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       clr,
    input  logic       push,
    input  logic [7:0] din,
    input  logic       pop,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign dout  = mem[rp];
    assign empty = (cnt == 3'd0);
    assign full  = (cnt == 3'd4);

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
            if (push && !full) begin
                mem[wp] <= din;
                wp      <= wp + 2'd1;
            end
            if (pop && !empty) begin
                rp <= rp + 2'd1;
            end
            case ({(push && !full), (pop && !empty)})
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

    typedef enum logic {S_IDLE, S_RUN} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] tx, rx;
    logic [3:0] edge_cnt;
    logic [10:0] cnt;
    logic [1:0] xfers;

    logic spe, spie, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] rate;
    logic [10:0] hm1;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'd0:    hm1 = 11'd0;
            4'd1:    hm1 = 11'd1;
            4'd2:    hm1 = 11'd3;
            4'd3:    hm1 = 11'd15;
            4'd4:    hm1 = 11'd31;
            4'd5:    hm1 = 11'd7;
            4'd6:    hm1 = 11'd63;
            4'd7:    hm1 = 11'd127;
            4'd8:    hm1 = 11'd255;
            4'd9:    hm1 = 11'd511;
            4'd10:   hm1 = 11'd1023;
            default: hm1 = 11'd2047;
        endcase
    end

    // FIFOs
    logic       wf_push, wf_pop, wf_empty, wf_full;
    logic       rf_push, rf_pop, rf_empty, rf_full;
    logic [7:0] wf_dout, rf_dout, rf_din;

    logic acc, wcol_set, clr_spif, clr_wcol, tick, finish;

    assign acc      = cyc_i & stb_i & ~ack_o;
    assign wf_push  = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
    assign wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wf_full;
    assign rf_pop   = acc & ~we_i & (adr_i == 2'd2) & ~rf_empty;
    assign clr_spif = acc & we_i & (adr_i == 2'd1) & dat_i[7];
    assign clr_wcol = acc & we_i & (adr_i == 2'd1) & dat_i[6];

    assign tick   = (cnt == hm1);
    assign finish = spe & (state == S_RUN) & tick & (edge_cnt == 4'd15);
    assign wf_pop = spe & (state == S_IDLE) & ~wf_empty;
    assign rf_push = finish;
    assign rf_din  = cpha ? {rx[6:0], miso_i} : rx;

    spi_fifo4 u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .push(wf_push), .din(dat_i), .pop(wf_pop),
        .dout(wf_dout), .empty(wf_empty), .full(wf_full)
    );

    spi_fifo4 u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~spe),
        .push(rf_push), .din(rf_din), .pop(rf_pop),
        .dout(rf_dout), .empty(rf_empty), .full(rf_full)
    );

    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr     <= 8'h10;
            sper     <= 8'h00;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            tx       <= 8'h00;
            rx       <= 8'h00;
            edge_cnt <= 4'd0;
            cnt      <= 11'd0;
            xfers    <= 2'd0;
            state    <= S_IDLE;
            sck_o    <= 1'b0;
            mosi_o   <= 1'b0;
        end else begin
            ack_o <= 1'b0;

            if (acc) begin
                ack_o <= 1'b1;
                case (adr_i)
                    2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                    2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_o <= rf_dout;
                    default: dat_o <= sper;
                endcase
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= dat_i;
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                state    <= S_IDLE;
                sck_o    <= 1'b0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
                xfers    <= 2'd0;
                cnt      <= 11'd0;
                edge_cnt <= 4'd0;
            end else begin
                if (clr_spif) spif <= 1'b0;
                if (clr_wcol) wcol <= 1'b0;
                if (wcol_set) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (!wf_empty) begin
                            if (cpha) begin
                                tx <= wf_dout;
                            end else begin
                                mosi_o <= wf_dout[7];
                                tx     <= {wf_dout[6:0], 1'b0};
                            end
                            cnt      <= 11'd0;
                            edge_cnt <= 4'd0;
                            state    <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt      <= 11'd0;
                            sck_o    <= ~sck_o;
                            edge_cnt <= edge_cnt + 4'd1;
                            if (cpha == 1'b0) begin
                                if (!edge_cnt[0]) begin
                                    rx <= {rx[6:0], miso_i};
                                end else if (edge_cnt != 4'd15) begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                if (!edge_cnt[0]) begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end
                            if (edge_cnt == 4'd15) begin
                                state <= S_IDLE;
                                if (xfers == icnt) begin
                                    xfers <= 2'd0;
                                    spif  <= 1'b1;
                                end else begin
                                    xfers <= xfers + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
