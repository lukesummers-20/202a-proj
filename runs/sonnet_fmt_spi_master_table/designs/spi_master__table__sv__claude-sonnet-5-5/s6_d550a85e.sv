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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_POST} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wf_mem [0:3];
    logic [1:0] wf_wp, wf_rp;
    logic [2:0] wf_cnt;
    logic [7:0] rf_mem [0:3];
    logic [1:0] rf_wp, rf_rp;
    logic [2:0] rf_cnt;

    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx;
    logic [1:0]  tcount;
    logic        sck_r, mosi_r;

    logic        spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;
    assign inta_o = spif & spcr[7];

    logic acc, wr, rd;
    assign acc = cyc_i & stb_i & ~ack_o;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    logic wf_full, wf_empty, rf_full, rf_empty;
    assign wf_full  = (wf_cnt == 3'd4);
    assign wf_empty = (wf_cnt == 3'd0);
    assign rf_full  = (rf_cnt == 3'd4);
    assign rf_empty = (rf_cnt == 3'd0);

    // half period minus one, in clk cycles
    logic [10:0] half_m1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    half_m1 = 11'd0;
            4'd1:    half_m1 = 11'd1;
            4'd2:    half_m1 = 11'd3;
            4'd3:    half_m1 = 11'd15;
            4'd4:    half_m1 = 11'd31;
            4'd5:    half_m1 = 11'd7;
            4'd6:    half_m1 = 11'd63;
            4'd7:    half_m1 = 11'd127;
            4'd8:    half_m1 = 11'd255;
            4'd9:    half_m1 = 11'd511;
            4'd10:   half_m1 = 11'd1023;
            4'd11:   half_m1 = 11'd2047;
            default: half_m1 = 11'd0;
        endcase
    end

    logic tick, start, done;
    assign tick  = (cnt == half_m1);
    assign start = (state == S_IDLE) && spe && !wf_empty;
    assign done  = (state == S_POST) && tick;

    logic wf_push, wcol_set, rf_pop, spif_set;
    assign wf_push  = wr && (adr_i == 2'd2) && spe && !wf_full;
    assign wcol_set = wr && (adr_i == 2'd2) && spe && wf_full;
    assign rf_pop   = rd && (adr_i == 2'd2) && !rf_empty;
    assign spif_set = done && (tcount == sper[7:6]);

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            2'd0:    rdata = spcr;
            2'd1:    rdata = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rdata = rf_mem[rf_rp];
            default: rdata = sper;
        endcase
    end

    logic [7:0] ld_byte;
    assign ld_byte = wf_mem[wf_rp];

    logic shift_ev;
    assign shift_ev = cpha ? ~ecnt[0] : ecnt[0];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wf_wp  <= 2'd0;
            wf_rp  <= 2'd0;
            wf_cnt <= 3'd0;
            rf_wp  <= 2'd0;
            rf_rp  <= 2'd0;
            rf_cnt <= 3'd0;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            tcount <= 2'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            state  <= S_IDLE;
        end else begin
            ack_o <= acc;
            if (rd) dat_o <= rdata;

            if (wr && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (wr && adr_i == 2'd3) sper <= dat_i;

            if (!spe) begin
                wf_wp  <= 2'd0;
                wf_rp  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_wp  <= 2'd0;
                rf_rp  <= 2'd0;
                rf_cnt <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcount <= 2'd0;
                state  <= S_IDLE;
                cnt    <= 11'd0;
                ecnt   <= 4'd0;
                sck_r  <= 1'b0;
            end else begin
                // write FIFO
                if (wf_push) begin
                    wf_mem[wf_wp] <= dat_i;
                    wf_wp <= wf_wp + 2'd1;
                end
                if (start) wf_rp <= wf_rp + 2'd1;
                wf_cnt <= wf_cnt + {2'b00, wf_push} - {2'b00, start};

                // read FIFO
                if (done) begin
                    rf_mem[rf_wp] <= rx;
                    rf_wp <= rf_wp + 2'd1;
                end
                if (rf_pop) rf_rp <= rf_rp + 2'd1;
                rf_cnt <= rf_cnt + {2'b00, done} - {2'b00, rf_pop};

                // flags
                if (spif_set) spif <= 1'b1;
                else if (wr && adr_i == 2'd1 && dat_i[7]) spif <= 1'b0;

                if (wcol_set) wcol <= 1'b1;
                else if (wr && adr_i == 2'd1 && dat_i[6]) wcol <= 1'b0;

                if (spif_set) tcount <= 2'd0;
                else if (done) tcount <= tcount + 2'd1;

                // engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (start) begin
                            if (cpha) begin
                                tx <= ld_byte;
                            end else begin
                                mosi_r <= ld_byte[7];
                                tx     <= {ld_byte[6:0], 1'b0};
                            end
                            state <= S_RUN;
                            cnt   <= 11'd0;
                            ecnt  <= 4'd0;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            sck_r <= ~sck_r;
                            cnt   <= 11'd0;
                            ecnt  <= ecnt + 4'd1;
                            if (shift_ev) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end else begin
                                rx <= {rx[6:0], miso_i};
                            end
                            if (ecnt == 4'd15) state <= S_POST;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_POST
                        if (tick) begin
                            state <= S_IDLE;
                            cnt   <= 11'd0;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
