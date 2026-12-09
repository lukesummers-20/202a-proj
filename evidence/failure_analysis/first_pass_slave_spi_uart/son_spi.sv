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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
    logic [2:0] wf_cnt, rf_cnt;

    logic [7:0]  tx_sh, rx_sh;
    logic [3:0]  ecnt;
    logic [10:0] cnt;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha, spie;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [10:0] hpm1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hpm1 = 11'd0;
            4'b0001: hpm1 = 11'd1;
            4'b0010: hpm1 = 11'd3;
            4'b0011: hpm1 = 11'd15;
            4'b0100: hpm1 = 11'd31;
            4'b0101: hpm1 = 11'd7;
            4'b0110: hpm1 = 11'd63;
            4'b0111: hpm1 = 11'd127;
            4'b1000: hpm1 = 11'd255;
            4'b1001: hpm1 = 11'd511;
            4'b1010: hpm1 = 11'd1023;
            4'b1011: hpm1 = 11'd2047;
            default: hpm1 = 11'd2047;
        endcase
    end

    logic do_acc, do_wr, do_rd;
    assign do_acc = cyc_i & stb_i & ~ack_o;
    assign do_wr  = do_acc & we_i;
    assign do_rd  = do_acc & ~we_i;

    logic wf_full, wf_empty, rf_full, rf_empty;
    assign wf_full  = (wf_cnt == 3'd4);
    assign wf_empty = (wf_cnt == 3'd0);
    assign rf_full  = (rf_cnt == 3'd4);
    assign rf_empty = (rf_cnt == 3'd0);

    logic wf_push, wcol_set, wf_pop, rf_pop, rf_push;
    assign wf_push  = do_wr && (adr_i == 2'd2) && spe && !wf_full;
    assign wcol_set = do_wr && (adr_i == 2'd2) && spe && wf_full;
    assign wf_pop   = spe && (state == S_IDLE) && !wf_empty;
    assign rf_pop   = do_rd && (adr_i == 2'd2) && spe && !rf_empty;
    assign rf_push  = spe && (state == S_FIN);

    logic [7:0] rd_data;
    always_comb begin
        case (adr_i)
            2'd0:    rd_data = spcr;
            2'd1:    rd_data = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_data = rmem[rf_rp];
            default: rd_data = sper;
        endcase
    end

    assign inta_o = spif & spie;

    // FIFO memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wf_push) wmem[wf_wp] <= dat_i;
        if (rf_push) rmem[rf_wp] <= rx_sh;
    end

    logic [7:0] wf_byte;
    assign wf_byte = wmem[wf_rp];

    logic clr_spif, clr_wcol;
    assign clr_spif = do_wr && (adr_i == 2'd1) && dat_i[7];
    assign clr_wcol = do_wr && (adr_i == 2'd1) && dat_i[6];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            state  <= S_IDLE;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wf_wp  <= 2'd0;
            wf_rp  <= 2'd0;
            rf_wp  <= 2'd0;
            rf_rp  <= 2'd0;
            wf_cnt <= 3'd0;
            rf_cnt <= 3'd0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
            ecnt   <= 4'd0;
            cnt    <= 11'd0;
            tcnt   <= 2'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;
            if (do_acc) dat_o <= rd_data;

            if (do_wr) begin
                case (adr_i)
                    2'd0:    spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd3:    sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                state  <= S_IDLE;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                wf_wp  <= 2'd0;
                wf_rp  <= 2'd0;
                rf_wp  <= 2'd0;
                rf_rp  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_cnt <= 3'd0;
                ecnt   <= 4'd0;
                tcnt   <= 2'd0;
                cnt    <= 11'd0;
                sck_o  <= 1'b0;
            end else begin
                // flags
                if (clr_spif) spif <= 1'b0;
                if (clr_wcol) wcol <= 1'b0;
                if (wcol_set) wcol <= 1'b1;

                // write FIFO pointers/count
                if (wf_push) wf_wp <= wf_wp + 2'd1;
                if (wf_pop)  wf_rp <= wf_rp + 2'd1;
                case ({wf_push, wf_pop})
                    2'b10:   wf_cnt <= wf_cnt + 3'd1;
                    2'b01:   wf_cnt <= wf_cnt - 3'd1;
                    default: ;
                endcase

                // read FIFO pointers/count
                if (rf_push) rf_wp <= rf_wp + 2'd1;
                if (rf_pop)  rf_rp <= rf_rp + 2'd1;
                case ({rf_push, rf_pop})
                    2'b10:   rf_cnt <= rf_cnt + 3'd1;
                    2'b01:   rf_cnt <= rf_cnt - 3'd1;
                    default: ;
                endcase

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        ecnt  <= 4'd0;
                        if (!wf_empty) begin
                            tx_sh  <= cpha ? wf_byte : {wf_byte[6:0], 1'b0};
                            mosi_o <= wf_byte[7];
                            cnt    <= hpm1;
                            state  <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            cnt   <= hpm1;
                            sck_o <= ~sck_o;
                            ecnt  <= ecnt + 4'd1;
                            if (cpha != ecnt[0]) begin
                                // output edge: trailing for CPHA=0, leading for CPHA=1
                                mosi_o <= tx_sh[7];
                                tx_sh  <= {tx_sh[6:0], 1'b0};
                            end else begin
                                // sampling edge
                                rx_sh <= {rx_sh[6:0], miso_i};
                            end
                            if (ecnt == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: begin // S_FIN
                        sck_o <= cpol;
                        if (tcnt == sper[7:6]) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

endmodule
