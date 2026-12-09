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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;

    state_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic        spe, cpol, cpha, spie;
    logic [1:0]  icnt;

    logic [10:0] cnt, hm1;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx;
    logic [1:0]  tcnt;
    logic        sck_r;
    logic        mosi_r;

    logic        acc, tick, leading, complete;
    logic        wpush, wpop, rpush, rpop;
    logic [7:0]  wdout, rdout, rxfinal;
    logic        wempty, wfull, rempty, rfull;
    logic        flush;
    logic [7:0]  rdmux;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign flush = ~spe;

    assign acc = cyc_i & stb_i & ~ack_o;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 11'd0;
            4'b0001: hm1 = 11'd1;
            4'b0010: hm1 = 11'd3;
            4'b0011: hm1 = 11'd15;
            4'b0100: hm1 = 11'd31;
            4'b0101: hm1 = 11'd7;
            4'b0110: hm1 = 11'd63;
            4'b0111: hm1 = 11'd127;
            4'b1000: hm1 = 11'd255;
            4'b1001: hm1 = 11'd511;
            4'b1010: hm1 = 11'd1023;
            4'b1011: hm1 = 11'd2047;
            default: hm1 = 11'd0;
        endcase
    end

    assign tick     = (cnt == 11'd0);
    assign leading  = ~ecnt[0];
    assign complete = spe && (state == S_RUN) && tick && (ecnt == 4'd15);
    assign rxfinal  = cpha ? {rx[6:0], miso_i} : rx;

    assign wpush = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign rpop  = acc & ~we_i & (adr_i == 2'd2) & spe;
    assign wpop  = spe & (state == S_IDLE) & ~wempty;
    assign rpush = complete;

    always_comb begin
        case (adr_i)
            2'd0:    rdmux = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdmux = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdmux = rdout;
            default: rdmux = sper;
        endcase
    end

    spi_fifo4 u_wfifo (
        .clk_i(clk_i), .rst_i(rst_i), .flush(flush),
        .push(wpush), .din(dat_i), .pop(wpop), .dout(wdout),
        .empty(wempty), .full(wfull)
    );

    spi_fifo4 u_rfifo (
        .clk_i(clk_i), .rst_i(rst_i), .flush(flush),
        .push(rpush), .din(rxfinal), .pop(rpop), .dout(rdout),
        .empty(rempty), .full(rfull)
    );

    // bus side
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spcr  <= 8'h10;
            sper  <= 8'h00;
        end else begin
            ack_o <= acc;
            if (acc) begin
                dat_o <= rdmux;
                if (we_i && adr_i == 2'd0) spcr <= dat_i;
                if (we_i && adr_i == 2'd3) sper <= dat_i;
            end
        end
    end

    // flags
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else if (!spe) begin
            spif <= 1'b0;
            wcol <= 1'b0;
        end else begin
            if (acc && we_i && adr_i == 2'd1) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end
            if (acc && we_i && adr_i == 2'd2 && wfull) wcol <= 1'b1;
            if (complete && (tcnt == icnt)) spif <= 1'b1;
        end
    end

    // transfer engine
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state  <= S_IDLE;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            tcnt   <= 2'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
        end else if (!spe) begin
            state <= S_IDLE;
            tcnt  <= 2'd0;
            ecnt  <= 4'd0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (!wempty) begin
                        state  <= S_RUN;
                        cnt    <= hm1;
                        ecnt   <= 4'd0;
                        sck_r  <= cpol;
                        rx     <= 8'h00;
                        if (cpha) begin
                            tx <= wdout;
                        end else begin
                            mosi_r <= wdout[7];
                            tx     <= {wdout[6:0], 1'b0};
                        end
                    end
                end
                S_RUN: begin
                    if (!tick) begin
                        cnt <= cnt - 11'd1;
                    end else begin
                        cnt   <= hm1;
                        sck_r <= ~sck_r;
                        ecnt  <= ecnt + 4'd1;
                        if (leading) begin
                            if (cpha) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end else begin
                                rx <= {rx[6:0], miso_i};
                            end
                        end else begin
                            if (cpha) begin
                                rx <= {rx[6:0], miso_i};
                            end else begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                        end
                        if (ecnt == 4'd15) begin
                            state <= S_IDLE;
                            if (tcnt == icnt) tcnt <= 2'd0;
                            else              tcnt <= tcnt + 2'd1;
                        end
                    end
                end
                default: state <= S_IDLE;
            endcase
        end
    end

    assign sck_o  = spe ? ((state == S_RUN) ? sck_r : cpol) : 1'b0;
    assign mosi_o = mosi_r;

    always_comb begin
        inta_o = spif & spie;
    end

endmodule

module spi_fifo4 (
    input  logic       clk_i,
    input  logic       rst_i,
    input  logic       flush,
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
    logic       do_push, do_pop;

    assign empty   = (cnt == 3'd0);
    assign full    = (cnt == 3'd4);
    assign do_push = push & ~full;
    assign do_pop  = pop & ~empty;
    assign dout    = mem[rp];

    always_ff @(posedge clk_i) begin
        if (do_push) mem[wp] <= din;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            wp  <= 2'd0;
            rp  <= 2'd0;
            cnt <= 3'd0;
        end else if (flush) begin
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
endmodule
