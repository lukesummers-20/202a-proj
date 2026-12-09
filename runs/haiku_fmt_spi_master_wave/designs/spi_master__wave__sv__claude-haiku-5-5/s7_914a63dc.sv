module spi_fifo4 (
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
    logic [1:0] wp;
    logic [1:0] rp;
    logic [2:0] cnt;
    logic       do_push;
    logic       do_pop;

    always_comb begin
        empty   = (cnt == 3'd0);
        full    = (cnt == 3'd4);
        dout    = mem[rp];
        do_push = push & ~full;
        do_pop  = pop & ~empty;
    end

    always_ff @(posedge clk_i) begin
        if (do_push) begin
            mem[wp] <= din;
        end
    end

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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;

    // configuration registers
    logic [1:0] spr;
    logic [1:0] espr;
    logic       cpha;
    logic       cpol;
    logic       rsv_c;
    logic       rsv_e_dummy;
    logic [3:0] rsv_e;
    logic       spe;
    logic       spie;
    logic [1:0] icnt;

    // status
    logic       spif;
    logic       wcol;

    // core state
    state_t     state;
    logic [10:0] cnt;
    logic [10:0] hm1;
    logic [3:0] edg;
    logic [7:0] txsh;
    logic [7:0] rxsh;
    logic [1:0] bcnt;

    // bus
    logic       acc;

    // FIFOs
    logic [7:0] wf_dout;
    logic       wf_empty;
    logic       wf_full;
    logic [7:0] rf_dout;
    logic       rf_empty;
    logic       rf_full;
    logic       wf_push;
    logic       wf_pop;
    logic       rf_push;
    logic       rf_pop;

    always_comb begin
        acc = cyc_i & stb_i & ~ack_o;
        wf_push = acc & we_i & (adr_i == 2'd2) & spe & ~wf_full;
        rf_pop  = acc & ~we_i & (adr_i == 2'd2);
        wf_pop  = (state == S_IDLE) & spe & ~wf_empty;
        rf_push = (state == S_DONE) & spe;
    end

    always_comb begin
        case ({espr, spr})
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

    always_comb begin
        inta_o = spif & spie;
    end

    spi_fifo4 u_wf (
        .clk_i(clk_i),
        .rst_i(rst_i),
        .clr(~spe),
        .push(wf_push),
        .pop(wf_pop),
        .din(dat_i),
        .dout(wf_dout),
        .empty(wf_empty),
        .full(wf_full)
    );

    spi_fifo4 u_rf (
        .clk_i(clk_i),
        .rst_i(rst_i),
        .clr(~spe),
        .push(rf_push),
        .pop(rf_pop),
        .din(rxsh),
        .dout(rf_dout),
        .empty(rf_empty),
        .full(rf_full)
    );

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spr      <= 2'd0;
            cpha     <= 1'b0;
            cpol     <= 1'b0;
            rsv_c    <= 1'b0;
            spe      <= 1'b0;
            spie     <= 1'b0;
            espr     <= 2'd0;
            rsv_e    <= 4'd0;
            icnt     <= 2'd0;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            ack_o    <= 1'b0;
            dat_o    <= 8'd0;
            state    <= S_IDLE;
            cnt      <= 11'd0;
            edg      <= 4'd0;
            txsh     <= 8'd0;
            rxsh     <= 8'd0;
            mosi_o   <= 1'b0;
            sck_o    <= 1'b0;
            bcnt     <= 2'd0;
        end else begin
            ack_o <= acc;

            // ---------------- bus interface ----------------
            if (acc) begin
                if (!we_i) begin
                    case (adr_i)
                        2'd0: dat_o <= {spie, spe, rsv_c, 1'b1, cpol, cpha, spr};
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rf_dout;
                        2'd3: dat_o <= {icnt, rsv_e, espr};
                        default: dat_o <= 8'd0;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: begin
                            spr   <= dat_i[1:0];
                            cpha  <= dat_i[2];
                            cpol  <= dat_i[3];
                            rsv_c <= dat_i[5];
                            spe   <= dat_i[6];
                            spie  <= dat_i[7];
                        end
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd2: begin
                            if (spe && wf_full) wcol <= 1'b1;
                        end
                        2'd3: begin
                            espr  <= dat_i[1:0];
                            rsv_e <= dat_i[5:2];
                            icnt  <= dat_i[7:6];
                        end
                        default: ;
                    endcase
                end
            end

            // ---------------- transfer engine ----------------
            if (!spe) begin
                state  <= S_IDLE;
                cnt    <= 11'd0;
                edg    <= 4'd0;
                sck_o  <= 1'b0;
                bcnt   <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
            end else begin
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (!wf_empty) begin
                            state <= S_RUN;
                            cnt   <= 11'd0;
                            edg   <= 4'd0;
                            txsh  <= wf_dout;
                            if (!cpha) mosi_o <= wf_dout[7];
                        end
                    end

                    S_RUN: begin
                        if (cnt == hm1) begin
                            cnt   <= 11'd0;
                            sck_o <= ~sck_o;
                            edg   <= edg + 4'd1;
                            if (!edg[0]) begin
                                // leading edge
                                if (!cpha) begin
                                    rxsh <= {rxsh[6:0], miso_i};
                                end else begin
                                    mosi_o <= txsh[7];
                                    txsh   <= {txsh[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge
                                if (cpha) begin
                                    rxsh <= {rxsh[6:0], miso_i};
                                end else begin
                                    mosi_o <= txsh[6];
                                    txsh   <= {txsh[6:0], 1'b0};
                                end
                            end
                            if (edg == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end

                    S_DONE: begin
                        state <= S_IDLE;
                        if (bcnt == icnt) begin
                            spif <= 1'b1;
                            bcnt <= 2'd0;
                        end else begin
                            bcnt <= bcnt + 2'd1;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
