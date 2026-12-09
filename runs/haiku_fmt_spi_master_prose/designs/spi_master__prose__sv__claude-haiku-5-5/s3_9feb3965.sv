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
    logic [1:0] rp, wp;
    logic [2:0] cnt;
    logic       do_push, do_pop;

    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;
    assign dout    = mem[rp];
    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            rp  <= 2'd0;
            wp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            if (do_push && !do_pop)      cnt <= cnt + 3'd1;
            else if (do_pop && !do_push) cnt <= cnt - 3'd1;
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

    typedef enum logic {S_IDLE, S_BUSY} state_t;

    state_t      state;
    logic [7:0]  spcr, sper, dat_q, rx_sh, tx_sh;
    logic        spif, wcol, ack_q, sck_q;
    logic [1:0]  bcnt;
    logic [3:0]  k;
    logic [11:0] cnt;

    logic        en, cpol, cpha;
    logic [3:0]  rate;
    logic [1:0]  icnt;
    logic [11:0] half;

    logic        acc, bus_wr, bus_rd;
    logic        wf_push, wf_pop, wf_empty, wf_full;
    logic [7:0]  wf_dout;
    logic        rf_push, rf_pop, rf_empty, rf_full;
    logic [7:0]  rf_dout, rf_din;
    logic        sample_en, shift_en, tick;

    function automatic logic [11:0] half_of(input logic [3:0] c);
        case (c)
            4'd0:    half_of = 12'd1;
            4'd1:    half_of = 12'd2;
            4'd2:    half_of = 12'd4;
            4'd3:    half_of = 12'd16;
            4'd4:    half_of = 12'd32;
            4'd5:    half_of = 12'd8;
            4'd6:    half_of = 12'd64;
            4'd7:    half_of = 12'd128;
            4'd8:    half_of = 12'd256;
            4'd9:    half_of = 12'd512;
            4'd10:   half_of = 12'd1024;
            4'd11:   half_of = 12'd2048;
            default: half_of = 12'd2048;
        endcase
    endfunction

    assign en    = spcr[6];
    assign cpol  = spcr[3];
    assign cpha  = spcr[2];
    assign rate  = {sper[1:0], spcr[1:0]};
    assign icnt  = sper[7:6];
    assign half  = half_of(rate);

    assign acc    = cyc_i & stb_i & ~ack_q;
    assign bus_wr = acc & we_i;
    assign bus_rd = acc & ~we_i;

    assign wf_push = bus_wr & (adr_i == 2'd2) & en;
    assign wf_pop  = (state == S_IDLE) & en & ~wf_empty;

    assign tick    = (state == S_BUSY) & (cnt == 12'd0);
    assign rf_push = tick & (k == 4'd15) & en;
    assign rf_pop  = bus_rd & (adr_i == 2'd2);
    assign rf_din  = cpha ? {rx_sh[6:0], miso_i} : rx_sh;

    assign sample_en = cpha ? k[0] : ~k[0];
    assign shift_en  = cpha ? (~k[0] & (k != 4'd0)) : k[0];

    assign sck_o  = sck_q;
    assign mosi_o = tx_sh[7];
    assign ack_o  = ack_q;
    assign inta_o = spif & spcr[7];
    assign dat_o  = dat_q;

    spi_fifo u_wf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~en),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .empty(wf_empty), .full(wf_full)
    );

    spi_fifo u_rf (
        .clk_i(clk_i), .rst_i(rst_i), .clr(~en),
        .push(rf_push), .pop(rf_pop), .din(rf_din),
        .dout(rf_dout), .empty(rf_empty), .full(rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            bcnt   <= 2'd0;
            ack_q  <= 1'b0;
            dat_q  <= 8'h00;
            state  <= S_IDLE;
            sck_q  <= 1'b0;
            cnt    <= 12'd0;
            k      <= 4'd0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
        end else begin
            ack_q <= acc;

            if (bus_rd) begin
                case (adr_i)
                    2'd0: dat_q <= spcr;
                    2'd1: dat_q <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_q <= rf_dout;
                    2'd3: dat_q <= sper;
                endcase
            end

            if (bus_wr) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: if (en && wf_full) wcol <= 1'b1;
                    2'd3: sper <= dat_i;
                endcase
            end

            if (!en) begin
                state <= S_IDLE;
                sck_q <= 1'b0;
                cnt   <= 12'd0;
                k     <= 4'd0;
                bcnt  <= 2'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_q <= cpol;
                        if (wf_pop) begin
                            state <= S_BUSY;
                            tx_sh <= wf_dout;
                            cnt   <= half - 12'd1;
                            k     <= 4'd0;
                        end
                    end
                    S_BUSY: begin
                        if (cnt == 12'd0) begin
                            sck_q <= ~sck_q;
                            k     <= k + 4'd1;
                            cnt   <= half - 12'd1;
                            if (sample_en) rx_sh <= {rx_sh[6:0], miso_i};
                            if (shift_en)  tx_sh <= {tx_sh[6:0], 1'b0};
                            if (k == 4'd15) begin
                                state <= S_IDLE;
                                if (bcnt == icnt) begin
                                    bcnt <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    bcnt <= bcnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt - 12'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
