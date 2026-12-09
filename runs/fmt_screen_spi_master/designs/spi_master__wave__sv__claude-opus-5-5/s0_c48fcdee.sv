module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_ni,
    input  logic       clr_i,
    input  logic       we_i,
    input  logic [7:0] din_i,
    input  logic       re_i,
    output logic [7:0] dout_o,
    output logic       full_o,
    output logic       empty_o
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_wr, do_rd;

    assign full_o  = (cnt == 3'd4);
    assign empty_o = (cnt == 3'd0);
    assign dout_o  = mem[rp];

    always_comb begin
        do_wr = we_i & ~full_o;
        do_rd = re_i & ~empty_o;
    end

    always_ff @(posedge clk_i) begin
        if (do_wr && !clr_i) mem[wp] <= din_i;
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr_i) begin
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

    typedef enum logic [0:0] {S_IDLE, S_ACTIVE} state_t;

    logic [7:0] spcr, sper;
    logic       spie, spe, cpol, cpha;
    logic [3:0] rate;
    logic [1:0] icnt;

    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};
    assign icnt = sper[7:6];

    logic wb_acc, wb_wr_ack;
    assign wb_acc    = cyc_i & stb_i;
    assign wb_wr_ack = wb_acc & ack_o & we_i;

    // FIFOs
    logic       wfwe, wfre, wffull, wfempty;
    logic [7:0] wfdout;
    logic       rfwe, rfre, rffull, rfempty;
    logic [7:0] rfdout, rfdin;

    assign wfwe = wb_wr_ack & (adr_i == 2'd2) & spe;
    assign rfre = wb_acc & ack_o & ~we_i & (adr_i == 2'd2);

    state_t state;
    assign wfre = spe & (state == S_IDLE) & ~wfempty;

    spi_fifo4 u_wfifo (
        .clk_i(clk_i), .rst_ni(rst_i), .clr_i(~spe),
        .we_i(wfwe), .din_i(dat_i), .re_i(wfre),
        .dout_o(wfdout), .full_o(wffull), .empty_o(wfempty)
    );

    spi_fifo4 u_rfifo (
        .clk_i(clk_i), .rst_ni(rst_i), .clr_i(~spe),
        .we_i(rfwe), .din_i(rfdin), .re_i(rfre),
        .dout_o(rfdout), .full_o(rffull), .empty_o(rfempty)
    );

    // status flags
    logic       spif, wcol;
    logic [1:0] tcnt;
    logic [7:0] spsr;
    assign spsr = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};

    // registers & ack
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= wb_acc & ~ack_o;
            if (wb_wr_ack) begin
                if (adr_i == 2'd0) spcr <= dat_i | 8'h10;
                if (adr_i == 2'd3) sper <= dat_i;
            end
            if (wb_acc & ~ack_o) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rfdout;
                    default: dat_o <= sper;
                endcase
            end
        end
    end

    // flags
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif   <= 1'b0;
            wcol   <= 1'b0;
            tcnt   <= 2'd0;
            inta_o <= 1'b0;
        end else begin
            inta_o <= spif & spie;
            if (!spe) begin
                spif <= 1'b0;
                wcol <= 1'b0;
                tcnt <= 2'd0;
            end else begin
                if (wb_wr_ack && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (rfwe) begin
                    if (tcnt == icnt) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
                if (wfwe & wffull) wcol <= 1'b1;
            end
        end
    end

    // divider
    logic [10:0] hmax;
    always_comb begin
        case (rate)
            4'b0000: hmax = 11'd0;
            4'b0001: hmax = 11'd1;
            4'b0010: hmax = 11'd3;
            4'b0011: hmax = 11'd15;
            4'b0100: hmax = 11'd31;
            4'b0101: hmax = 11'd7;
            4'b0110: hmax = 11'd63;
            4'b0111: hmax = 11'd127;
            4'b1000: hmax = 11'd255;
            4'b1001: hmax = 11'd511;
            4'b1010: hmax = 11'd1023;
            default: hmax = 11'd2047;
        endcase
    end

    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx;
    logic        sck_r, mosi_r;

    assign sck_o  = spe & sck_r;
    assign mosi_o = mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state  <= S_IDLE;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            rfwe   <= 1'b0;
            rfdin  <= 8'h00;
        end else if (!spe) begin
            state <= S_IDLE;
            sck_r <= cpol;
            cnt   <= 11'd0;
            ecnt  <= 4'd0;
            rfwe  <= 1'b0;
        end else begin
            rfwe <= 1'b0;
            case (state)
                S_IDLE: begin
                    sck_r <= cpol;
                    if (!wfempty) begin
                        if (cpha) begin
                            tx <= wfdout;
                        end else begin
                            tx     <= {wfdout[6:0], 1'b0};
                            mosi_r <= wfdout[7];
                        end
                        cnt   <= 11'd0;
                        ecnt  <= 4'd0;
                        state <= S_ACTIVE;
                    end
                end
                S_ACTIVE: begin
                    if (cnt == hmax) begin
                        cnt   <= 11'd0;
                        sck_r <= ~sck_r;
                        ecnt  <= ecnt + 4'd1;
                        if (!ecnt[0]) begin
                            // leading edge
                            if (cpha) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end else begin
                                rx <= {rx[6:0], miso_i};
                            end
                        end else begin
                            // trailing edge
                            if (cpha) begin
                                rx <= {rx[6:0], miso_i};
                            end else begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (ecnt == 4'd15) begin
                                state <= S_IDLE;
                                rfwe  <= 1'b1;
                                rfdin <= cpha ? {rx[6:0], miso_i} : rx;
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

endmodule
