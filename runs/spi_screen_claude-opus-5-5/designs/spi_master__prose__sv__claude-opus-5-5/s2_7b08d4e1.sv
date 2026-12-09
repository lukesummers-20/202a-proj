module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       we,
    input  logic [7:0] din,
    input  logic       re,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;
    logic       do_w, do_r;

    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);
    assign do_w  = we & ~full;
    assign do_r  = re & ~empty;
    assign dout  = mem[rp];

    always_ff @(posedge clk_i) begin
        if (do_w && !clr) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_n) begin
        if (!rst_n) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (clr) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else begin
            if (do_w) wp <= wp + 2'd1;
            if (do_r) rp <= rp + 2'd1;
            cnt <= cnt + {2'b00, do_w} - {2'b00, do_r};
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
    typedef enum logic [1:0] {S_IDLE, S_REST, S_ACTIVE} state_t;

    logic [7:0] spcr, sper;
    logic       spie, spe, cpol, cpha;
    logic [1:0] spr, espr, icnt;
    logic       spif, wcol;

    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spr  = spcr[1:0];
    assign icnt = sper[7:6];
    assign espr = sper[1:0];

    // bus
    logic wb_acc, wb_new, wb_wr;
    assign wb_acc = cyc_i & stb_i;
    assign wb_new = wb_acc & ~ack_o;
    assign wb_wr  = wb_new & we_i;

    // fifos
    logic       wfwe, wfre, wffull, wfempty;
    logic [7:0] wfdout;
    logic       rfwe, rfre, rffull, rfempty;
    logic [7:0] rfdin, rfdout;

    assign wfwe = wb_wr & (adr_i == 2'd2) & spe & ~wffull;
    assign rfre = wb_acc & ack_o & ~we_i & (adr_i == 2'd2);

    spi_fifo4 u_wf (.clk_i(clk_i), .rst_n(rst_i), .clr(~spe), .we(wfwe), .din(dat_i),
                    .re(wfre), .dout(wfdout), .full(wffull), .empty(wfempty));
    spi_fifo4 u_rf (.clk_i(clk_i), .rst_n(rst_i), .clr(~spe), .we(rfwe), .din(rfdin),
                    .re(rfre), .dout(rfdout), .full(rffull), .empty(rfempty));

    logic [7:0] spsr;
    assign spsr = {spif, wcol, 2'b00, wffull, wfempty, rffull, rfempty};

    // registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;
            sper <= 8'h00;
        end else if (wb_wr) begin
            if (adr_i == 2'd0) spcr <= dat_i | 8'h10;
            if (adr_i == 2'd3) sper <= dat_i;
        end
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= wb_new;
            if (wb_new) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rfdout;
                    default: dat_o <= sper;
                endcase
            end
        end
    end

    // rate decode (half period - 1)
    logic [11:0] half_m1;
    always_comb begin
        case ({espr, spr})
            4'b0000: half_m1 = 12'd0;
            4'b0001: half_m1 = 12'd1;
            4'b0010: half_m1 = 12'd3;
            4'b0011: half_m1 = 12'd15;
            4'b0100: half_m1 = 12'd31;
            4'b0101: half_m1 = 12'd7;
            4'b0110: half_m1 = 12'd63;
            4'b0111: half_m1 = 12'd127;
            4'b1000: half_m1 = 12'd255;
            4'b1001: half_m1 = 12'd511;
            4'b1010: half_m1 = 12'd1023;
            4'b1011: half_m1 = 12'd2047;
            default: half_m1 = 12'd0;
        endcase
    end

    // engine
    state_t      state;
    logic [11:0] cnt;
    logic [2:0]  bcnt;
    logic        sck_r;
    logic [7:0]  tsr, rsr;
    logic        mosi_r;
    logic        rfwe_r;
    logic [7:0]  rfdin_r;

    assign wfre   = spe & (state == S_IDLE) & ~wfempty;
    assign rfwe   = rfwe_r;
    assign rfdin  = rfdin_r;
    assign sck_o  = spe & sck_r;
    assign mosi_o = mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state   <= S_IDLE;
            cnt     <= 12'd0;
            bcnt    <= 3'd0;
            sck_r   <= 1'b0;
            tsr     <= 8'h00;
            rsr     <= 8'h00;
            mosi_r  <= 1'b0;
            rfwe_r  <= 1'b0;
            rfdin_r <= 8'h00;
        end else if (!spe) begin
            state  <= S_IDLE;
            sck_r  <= 1'b0;
            rfwe_r <= 1'b0;
            cnt    <= 12'd0;
            bcnt   <= 3'd0;
        end else begin
            rfwe_r <= 1'b0;
            case (state)
                S_IDLE: begin
                    sck_r <= cpol;
                    if (!wfempty) begin
                        cnt  <= half_m1;
                        bcnt <= 3'd0;
                        if (cpha) begin
                            tsr <= wfdout;
                        end else begin
                            mosi_r <= wfdout[7];
                            tsr    <= {wfdout[6:0], 1'b0};
                        end
                        state <= S_REST;
                    end
                end
                S_REST: begin
                    if (cnt == 12'd0) begin
                        sck_r <= ~cpol;  // leading edge
                        cnt   <= half_m1;
                        if (cpha) begin
                            mosi_r <= tsr[7];
                            tsr    <= {tsr[6:0], 1'b0};
                        end else begin
                            rsr <= {rsr[6:0], miso_i};
                        end
                        state <= S_ACTIVE;
                    end else begin
                        cnt <= cnt - 12'd1;
                    end
                end
                S_ACTIVE: begin
                    if (cnt == 12'd0) begin
                        sck_r <= cpol;   // trailing edge
                        cnt   <= half_m1;
                        if (cpha) begin
                            rsr <= {rsr[6:0], miso_i};
                        end else begin
                            mosi_r <= tsr[7];
                            tsr    <= {tsr[6:0], 1'b0};
                        end
                        if (bcnt == 3'd7) begin
                            rfwe_r  <= 1'b1;
                            rfdin_r <= cpha ? {rsr[6:0], miso_i} : rsr;
                            state   <= S_IDLE;
                        end else begin
                            bcnt  <= bcnt + 3'd1;
                            state <= S_REST;
                        end
                    end else begin
                        cnt <= cnt - 12'd1;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    // status flags / interrupt
    logic [1:0] tcnt;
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
                if (wb_wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wb_wr && adr_i == 2'd2 && wffull)
                    wcol <= 1'b1;
                if (rfwe_r) begin
                    if (tcnt == icnt) begin
                        spif <= 1'b1;
                        tcnt <= 2'd0;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
            end
        end
    end

endmodule
