module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic [7:0] din,
    input  logic       we,
    input  logic       re,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [4];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_wr, do_rd;

    always_comb begin
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);
        dout  = mem[rp];
        do_wr = we & ~full;
        do_rd = re & ~empty;
    end

    always_ff @(posedge clk) begin
        if (do_wr && !clr) mem[wp] <= din;
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= '0;
            rp  <= '0;
            cnt <= '0;
        end else if (clr) begin
            wp  <= '0;
            rp  <= '0;
            cnt <= '0;
        end else begin
            if (do_wr) wp <= wp + 2'd1;
            if (do_rd) rp <= rp + 2'd1;
            cnt <= cnt + {2'b00, do_wr} - {2'b00, do_rd};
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

    typedef enum logic [1:0] {S_IDLE = 2'b00, S_LEAD = 2'b01, S_TRAIL = 2'b10} state_t;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic       spie, spe, cpol, cpha;
    logic [1:0] spr, espr, icnt;

    always_comb begin
        spie = spcr[7];
        spe  = spcr[6];
        cpol = spcr[3];
        cpha = spcr[2];
        spr  = spcr[1:0];
        espr = sper[1:0];
        icnt = sper[7:6];
    end

    // bus
    logic acc, eff, eff_wr, eff_rd;
    always_comb begin
        acc    = cyc_i & stb_i;
        eff    = acc & ~ack_o;
        eff_wr = eff & we_i;
        eff_rd = eff & ~we_i;
    end

    // FIFOs
    logic [7:0] wf_dout, rf_dout, rx;
    logic       wf_full, wf_empty, rf_full, rf_empty;
    logic       wf_we, wf_re, rf_we, rf_re;

    always_comb begin
        wf_we = eff_wr & (adr_i == 2'd2) & spe & ~wf_full;
        rf_re = eff_rd & (adr_i == 2'd2) & ~rf_empty;
    end

    spi_fifo4 u_wf (.clk(clk_i), .rst_n(rst_i), .clr(~spe), .din(dat_i), .we(wf_we),
                    .re(wf_re), .dout(wf_dout), .full(wf_full), .empty(wf_empty));
    spi_fifo4 u_rf (.clk(clk_i), .rst_n(rst_i), .clr(~spe), .din(rx), .we(rf_we),
                    .re(rf_re), .dout(rf_dout), .full(rf_full), .empty(rf_empty));

    logic [7:0] spsr;
    always_comb spsr = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    // ack / dat_o
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= eff;
            if (eff_rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rf_dout;
                    default: dat_o <= sper;
                endcase
            end
        end
    end

    // control registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;
            sper <= 8'h00;
        end else begin
            if (eff_wr && adr_i == 2'd0) spcr <= dat_i | 8'h10;
            if (eff_wr && adr_i == 2'd3) sper <= dat_i;
        end
    end

    // clock divider
    logic [11:0] reload, cnt;
    logic        ena;
    state_t      state;

    always_comb begin
        case ({espr, spr})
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
        ena = (cnt == 12'd0);
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) cnt <= '0;
        else if (!spe || state == S_IDLE || ena) cnt <= reload;
        else cnt <= cnt - 12'd1;
    end

    // transfer state machine
    logic [7:0] tx;
    logic [2:0] bcnt;

    always_comb wf_re = spe & (state == S_IDLE) & ~wf_empty;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state  <= S_IDLE;
            tx     <= '0;
            rx     <= '0;
            bcnt   <= '0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            rf_we  <= 1'b0;
        end else if (!spe) begin
            state <= S_IDLE;
            sck_o <= 1'b0;
            rf_we <= 1'b0;
            bcnt  <= '0;
        end else begin
            rf_we <= 1'b0;
            case (state)
                S_IDLE: begin
                    sck_o <= cpol;
                    bcnt  <= 3'd7;
                    if (!wf_empty) begin
                        state <= S_LEAD;
                        if (!cpha) begin
                            mosi_o <= wf_dout[7];
                            tx     <= {wf_dout[6:0], 1'b0};
                        end else begin
                            tx <= wf_dout;
                        end
                    end
                end
                S_LEAD: if (ena) begin
                    sck_o <= ~cpol;
                    state <= S_TRAIL;
                    if (cpha) begin
                        mosi_o <= tx[7];
                        tx     <= {tx[6:0], 1'b0};
                    end
                end
                S_TRAIL: if (ena) begin
                    sck_o <= cpol;
                    rx    <= {rx[6:0], miso_i};
                    if (!cpha) begin
                        mosi_o <= tx[7];
                        tx     <= {tx[6:0], 1'b0};
                    end
                    if (bcnt == 3'd0) begin
                        state <= S_IDLE;
                        rf_we <= 1'b1;
                    end else begin
                        bcnt  <= bcnt - 3'd1;
                        state <= S_LEAD;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    // transfer counter and flags
    logic [1:0] tcnt;
    logic       tirq;
    always_comb tirq = rf_we & (tcnt == 2'd0);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            tcnt   <= '0;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            inta_o <= 1'b0;
        end else begin
            if (!spe) begin
                tcnt <= icnt;
                spif <= 1'b0;
                wcol <= 1'b0;
            end else begin
                if (rf_we) tcnt <= (tcnt == 2'd0) ? icnt : tcnt - 2'd1;
                if (tirq) spif <= 1'b1;
                else if (eff_wr && adr_i == 2'd1 && dat_i[7]) spif <= 1'b0;
                if (eff_wr && adr_i == 2'd2 && wf_full) wcol <= 1'b1;
                else if (eff_wr && adr_i == 2'd1 && dat_i[6]) wcol <= 1'b0;
            end
            inta_o <= spif & spie;
        end
    end

endmodule
