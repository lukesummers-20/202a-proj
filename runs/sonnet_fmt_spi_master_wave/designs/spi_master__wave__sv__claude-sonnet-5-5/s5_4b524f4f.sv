module spi_fifo4 (
    input  logic       clk,
    input  logic       rst_n,
    input  logic       clr,
    input  logic       push,
    input  logic       pop,
    input  logic [7:0] din,
    output logic [7:0] dout,
    output logic       empty,
    output logic       full
);
    logic [7:0] mem [0:3];
    logic [1:0] wp, rp;
    logic [2:0] cnt;

    assign empty = (cnt == 3'd0);
    assign full  = (cnt == 3'd4);
    assign dout  = mem[rp];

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
            if (do_push) begin
                mem[wp] <= din;
                wp <= wp + 2'd1;
            end
            if (do_pop) rp <= rp + 2'd1;
            case ({do_push, do_pop})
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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [10:0] cnt;
    logic [10:0] hm1;
    logic [2:0]  bitcnt;
    logic [7:0]  tx, rx;
    logic [1:0]  icnt;

    logic spe, cpol, cpha, spie;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spie = spcr[7];

    logic access;
    assign access = cyc_i & stb_i & ~ack_o;

    // rate: half-period minus one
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

    // FIFOs
    logic       wf_push, wf_pop, wf_empty, wf_full;
    logic [7:0] wf_dout;
    logic       rf_push, rf_pop, rf_empty, rf_full;
    logic [7:0] rf_dout;

    assign wf_push = access & we_i & (adr_i == 2'd2) & spe;
    assign wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_push = (state == S_DONE) & spe;
    assign rf_pop  = access & ~we_i & (adr_i == 2'd2);

    spi_fifo4 u_wf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(wf_push), .pop(wf_pop), .din(dat_i),
        .dout(wf_dout), .empty(wf_empty), .full(wf_full)
    );

    spi_fifo4 u_rf (
        .clk(clk_i), .rst_n(rst_i), .clr(~spe),
        .push(rf_push), .pop(rf_pop), .din(rx),
        .dout(rf_dout), .empty(rf_empty), .full(rf_full)
    );

    assign inta_o = spif & spie;

    logic [7:0] spsr_val;
    assign spsr_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    logic tick, leading;
    assign tick    = (state == S_RUN) & (cnt == hm1);
    assign leading = (sck_o == cpol);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            cnt    <= 11'd0;
            bitcnt <= 3'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            icnt   <= 2'd0;
        end else begin
            ack_o <= access;

            // bus access
            if (access) begin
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
                        2'd1: dat_o <= spsr_val;
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= sper;
                    endcase
                end
            end

            // write collision
            if (wf_full & access & we_i & (adr_i == 2'd2) & spe) wcol <= 1'b1;

            if (!spe) begin
                state  <= S_IDLE;
                sck_o  <= 1'b0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                cnt    <= 11'd0;
                bitcnt <= 3'd0;
                icnt   <= 2'd0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        cnt   <= 11'd0;
                        bitcnt <= 3'd0;
                        if (!wf_empty) begin
                            if (cpha) begin
                                tx <= wf_dout;
                            end else begin
                                mosi_o <= wf_dout[7];
                                tx     <= {wf_dout[6:0], 1'b0};
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == hm1) cnt <= 11'd0;
                        else            cnt <= cnt + 11'd1;
                        if (tick) begin
                            sck_o <= ~sck_o;
                            if (leading) begin
                                if (!cpha) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                if (cpha) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                                bitcnt <= bitcnt + 3'd1;
                                if (bitcnt == 3'd7) state <= S_DONE;
                            end
                        end
                    end
                    S_DONE: begin
                        state <= S_IDLE;
                        if (icnt == sper[7:6]) begin
                            icnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            icnt <= icnt + 2'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
