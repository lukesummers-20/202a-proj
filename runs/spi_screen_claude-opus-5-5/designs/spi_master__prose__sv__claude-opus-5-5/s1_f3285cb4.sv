module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       full,
    output logic       empty
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign dout  = mem[rp];
    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);

    logic do_push, do_pop;
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;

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
            if (do_push) wp <= wp + 2'd1;
            if (do_pop)  rp <= rp + 2'd1;
            case ({do_push, do_pop})
                2'b10:   cnt <= cnt + 3'd1;
                2'b01:   cnt <= cnt - 3'd1;
                default: cnt <= cnt;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (do_push) mem[wp] <= din;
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
    typedef enum logic [1:0] {S_IDLE = 2'd0, S_LEAD = 2'd1, S_TRAIL = 2'd2} state_t;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic       spie, spe, cpol, cpha;
    logic [1:0] spr, espr, icnt;

    assign spie = spcr[7];
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spr  = spcr[1:0];
    assign icnt = sper[7:6];
    assign espr = sper[1:0];

    // bus
    logic acc, wr, rd;
    assign acc = cyc_i & stb_i & ~ack_o;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    // fifos
    logic       wf_push, wf_pop, wf_full, wf_empty;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_full, rf_empty;
    logic [7:0] rf_dout, rf_din;

    // SPI engine signals
    state_t      state;
    logic [11:0] cnt, half;
    logic [2:0]  bcnt;
    logic [7:0]  tx, rx;
    logic        sck, mosi;
    logic        done;
    logic [1:0]  tcnt;

    always_comb begin
        case ({espr, spr})
            4'b0000: half = 12'd0;
            4'b0001: half = 12'd1;
            4'b0010: half = 12'd3;
            4'b0011: half = 12'd15;
            4'b0100: half = 12'd31;
            4'b0101: half = 12'd7;
            4'b0110: half = 12'd63;
            4'b0111: half = 12'd127;
            4'b1000: half = 12'd255;
            4'b1001: half = 12'd511;
            4'b1010: half = 12'd1023;
            default: half = 12'd2047;
        endcase
    end

    always_comb begin
        wf_push = wr & (adr_i == 2'd2) & spe & ~wf_full;
        wf_pop  = spe & (state == S_IDLE) & ~wf_empty;
        done    = spe & (state == S_TRAIL) & (cnt == 12'd0) & (bcnt == 3'd0);
        rf_push = done;
        rf_din  = {rx[6:0], miso_i};
        rf_pop  = rd & (adr_i == 2'd2);
    end

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .full(wf_full), .empty(wf_empty)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rf_push), .pop(rf_pop), .din(rf_din),
        .dout(rf_dout), .full(rf_full), .empty(rf_empty)
    );

    // registers, ack, read data
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spcr  <= 8'h10;
            sper  <= 8'h00;
        end else begin
            ack_o <= acc;
            if (wr) begin
                if (adr_i == 2'd0) spcr <= dat_i | 8'h10;
                if (adr_i == 2'd3) sper <= dat_i;
            end
            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr | 8'h10;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                    2'd2: dat_o <= rf_dout;
                    default: dat_o <= sper;
                endcase
            end
        end
    end

    // status flags, transfer count, interrupt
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
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wr && adr_i == 2'd2 && wf_full) wcol <= 1'b1;
                if (done) begin
                    if (tcnt == icnt) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
            end
        end
    end

    // SPI engine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            sck   <= 1'b0;
            mosi  <= 1'b0;
            cnt   <= 12'd0;
            bcnt  <= 3'd0;
            tx    <= 8'h00;
            rx    <= 8'h00;
        end else if (!spe) begin
            state <= S_IDLE;
            sck   <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    sck <= cpol;
                    if (!wf_empty) begin
                        bcnt  <= 3'd7;
                        cnt   <= half;
                        state <= S_LEAD;
                        if (!cpha) begin
                            mosi <= wf_dout[7];
                            tx   <= {wf_dout[6:0], 1'b0};
                        end else begin
                            tx   <= wf_dout;
                        end
                    end
                end
                S_LEAD: begin
                    if (cnt == 12'd0) begin
                        sck   <= ~sck;
                        cnt   <= half;
                        state <= S_TRAIL;
                        if (cpha) begin
                            mosi <= tx[7];
                            tx   <= {tx[6:0], 1'b0};
                        end
                    end else begin
                        cnt <= cnt - 12'd1;
                    end
                end
                S_TRAIL: begin
                    if (cnt == 12'd0) begin
                        sck <= ~sck;
                        cnt <= half;
                        rx  <= {rx[6:0], miso_i};
                        if (!cpha) begin
                            mosi <= tx[7];
                            tx   <= {tx[6:0], 1'b0};
                        end
                        if (bcnt == 3'd0) begin
                            state <= S_IDLE;
                        end else begin
                            bcnt  <= bcnt - 3'd1;
                            state <= S_LEAD;
                        end
                    end else begin
                        cnt <= cnt - 12'd1;
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign sck_o  = sck;
    assign mosi_o = mosi;

endmodule
