module spi_fifo4 #(parameter int DW = 8) (
    input  logic          clk,
    input  logic          rst_n,
    input  logic          clr,
    input  logic [DW-1:0] din,
    input  logic          we,
    input  logic          re,
    output logic [DW-1:0] dout,
    output logic          full,
    output logic          empty
);
    logic [DW-1:0] mem [0:3];
    logic [1:0]    wp, rp;
    logic [2:0]    cnt;
    logic          do_we, do_re;

    assign empty = (cnt == 3'd0);
    assign full  = (cnt == 3'd4);
    assign do_re = re & ~empty;
    assign do_we = we & (~full | do_re);
    assign dout  = mem[rp];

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
            if (do_we) wp <= wp + 2'd1;
            if (do_re) rp <= rp + 2'd1;
            case ({do_we, do_re})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (do_we & ~clr) mem[wp] <= din;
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

    typedef enum logic [1:0] {
        S_IDLE = 2'b00,
        S_PH2  = 2'b01,
        S_PH1  = 2'b11
    } state_t;

    logic [7:0] spcr, sper, spsr;
    logic       wb_acc, wb_do, wb_wr;
    logic       wfwe, wfre, rfwe, rfre, wfov;
    logic       wffull, wfempty, rffull, rfempty;
    logic [7:0] wfdout, rdata;
    logic       spif, wcol, tirq;
    logic [11:0] clkcnt, reload;
    logic       ena;
    state_t     state;
    logic [2:0] bcnt;
    logic [7:0] treg;
    logic       sck_r;
    logic [1:0] tcnt;

    logic       spie, spe, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] espr;

    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign espr = {sper[1:0], spcr[1:0]};

    assign wb_acc = cyc_i & stb_i;
    assign wb_do  = wb_acc & ack_o;      // effect edge (once per access)
    assign wb_wr  = wb_do & we_i;

    // ack
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_o <= 1'b0;
        else        ack_o <= wb_acc & ~ack_o;
    end

    // registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;
            sper <= 8'h00;
        end else if (wb_wr) begin
            if (adr_i == 2'b00) spcr <= dat_i | 8'h10;
            if (adr_i == 2'b11) sper <= dat_i;
        end
    end

    assign wfwe = wb_wr & (adr_i == 2'b10);
    assign wfov = wfwe & wffull;
    assign rfre = wb_do & ~we_i & (adr_i == 2'b10);

    assign spsr = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};

    // read data
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) dat_o <= 8'h00;
        else if (wb_acc & ~ack_o) begin
            case (adr_i)
                2'b00: dat_o <= spcr;
                2'b01: dat_o <= spsr;
                2'b10: dat_o <= rdata;
                2'b11: dat_o <= sper;
            endcase
        end
    end

    // status flags
    logic wr_spsr;
    assign wr_spsr = wb_wr & (adr_i == 2'b01);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else if (!spe) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else begin
            spif <= (tirq | spif) & ~(wr_spsr & dat_i[7]);
            wcol <= (wfov | wcol) & ~(wr_spsr & dat_i[6]);
        end
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) inta_o <= 1'b0;
        else        inta_o <= spif & spie;
    end

    // FIFOs
    spi_fifo4 #(8) u_rfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe), .din(treg), .we(rfwe), .re(rfre),
        .dout(rdata), .full(rffull), .empty(rfempty));

    spi_fifo4 #(8) u_wfifo (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe), .din(dat_i), .we(wfwe), .re(wfre),
        .dout(wfdout), .full(wffull), .empty(wfempty));

    // clock divider
    always_comb begin
        case (espr)
            4'b0000: reload = 12'd0;
            4'b0001: reload = 12'd1;
            4'b0010: reload = 12'd3;
            4'b0011: reload = 12'd15;
            4'b0100: reload = 12'd31;
            4'b0101: reload = 12'd7;
            4'b0110: reload = 12'd63;
            4'b0111: reload = 12'd127;
            4'b1000: reload = 12'd255;
            4'b1001: reload = 12'd511;
            4'b1010: reload = 12'd1023;
            default: reload = 12'd2047;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) clkcnt <= 12'd0;
        else if (spe && (clkcnt != 12'd0) && (state != S_IDLE)) clkcnt <= clkcnt - 12'd1;
        else clkcnt <= reload;
    end

    assign ena = (clkcnt == 12'd0);

    // transfer state machine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            bcnt  <= 3'd0;
            treg  <= 8'h00;
            wfre  <= 1'b0;
            rfwe  <= 1'b0;
            sck_r <= 1'b0;
        end else if (!spe) begin
            state <= S_IDLE;
            bcnt  <= 3'd0;
            treg  <= 8'h00;
            wfre  <= 1'b0;
            rfwe  <= 1'b0;
            sck_r <= cpol;
        end else begin
            wfre <= 1'b0;
            rfwe <= 1'b0;
            case (state)
                S_IDLE: begin
                    bcnt  <= 3'd7;
                    treg  <= wfdout;
                    sck_r <= cpol;
                    if (!wfempty && !wfre) begin
                        wfre  <= 1'b1;
                        state <= S_PH2;
                        if (cpha) sck_r <= ~cpol;
                    end
                end
                S_PH2: begin
                    if (ena) begin
                        sck_r <= ~sck_r;
                        state <= S_PH1;
                    end
                end
                S_PH1: begin
                    if (ena) begin
                        treg <= {treg[6:0], miso_i};
                        bcnt <= bcnt - 3'd1;
                        if (bcnt == 3'd0) begin
                            state <= S_IDLE;
                            sck_r <= cpol;
                            rfwe  <= 1'b1;
                        end else begin
                            state <= S_PH2;
                            sck_r <= ~sck_r;
                        end
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign sck_o  = sck_r & spe;
    assign mosi_o = treg[7];

    // transfer count for interrupt
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) tcnt <= 2'd0;
        else if (!spe) tcnt <= icnt;
        else if (rfwe) begin
            if (tcnt != 2'd0) tcnt <= tcnt - 2'd1;
            else              tcnt <= icnt;
        end
    end

    assign tirq = (tcnt == 2'd0) & rfwe;

endmodule
