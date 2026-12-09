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

    typedef enum logic {IDLE, RUN} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wf_mem [4];
    logic [1:0] wf_wp, wf_rp;
    logic [2:0] wf_cnt;
    logic [7:0] rf_mem [4];
    logic [1:0] rf_wp, rf_rp;
    logic [2:0] rf_cnt;

    logic [11:0] cnt;
    logic [4:0]  ec;
    logic [7:0]  tx, rx;
    logic        sck_r, mosi_r;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [11:0] half_m1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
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

    logic acc, spdr_wr, spdr_rd;
    logic wf_full, wf_empty, rf_full, rf_empty;
    logic wf_push, wf_pop, rf_push, rf_pop;
    logic tick, finish;
    logic [7:0] rd_mux;

    assign acc      = cyc_i & stb_i & ~ack_o;
    assign spdr_wr  = acc & we_i & (adr_i == 2'd2);
    assign spdr_rd  = acc & ~we_i & (adr_i == 2'd2);
    assign wf_full  = (wf_cnt == 3'd4);
    assign wf_empty = (wf_cnt == 3'd0);
    assign rf_full  = (rf_cnt == 3'd4);
    assign rf_empty = (rf_cnt == 3'd0);

    assign tick     = (state == RUN) && (cnt == half_m1);
    assign finish   = tick && (ec == 5'd16);
    assign wf_push  = spdr_wr & spe & ~wf_full;
    assign wf_pop   = (state == IDLE) & spe & ~wf_empty;
    assign rf_push  = finish;
    assign rf_pop   = spdr_rd;

    always_comb begin
        case (adr_i)
            2'd0:    rd_mux = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rd_mux = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
            2'd2:    rd_mux = rf_mem[rf_rp];
            default: rd_mux = sper;
        endcase
    end

    assign sck_o  = spe ? ((state == RUN) ? sck_r : cpol) : 1'b0;
    assign mosi_o = mosi_r;
    assign inta_o = spif & spcr[7];

    logic [4:0] n_tick;
    assign n_tick = ec + 5'd1;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state  <= IDLE;
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wf_wp  <= 2'd0;
            wf_rp  <= 2'd0;
            wf_cnt <= 3'd0;
            rf_wp  <= 2'd0;
            rf_rp  <= 2'd0;
            rf_cnt <= 3'd0;
            cnt    <= 12'd0;
            ec     <= 5'd0;
            tx     <= 8'd0;
            rx     <= 8'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            tcnt   <= 2'd0;
            ack_o  <= 1'b0;
            dat_o  <= 8'd0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;
            if (acc) dat_o <= rd_mux;

            if (acc & we_i & (adr_i == 2'd0)) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (acc & we_i & (adr_i == 2'd3)) sper <= dat_i;

            // write FIFO
            if (wf_push) begin
                wf_mem[wf_wp] <= dat_i;
                wf_wp <= wf_wp + 2'd1;
            end
            if (wf_pop) wf_rp <= wf_rp + 2'd1;
            if (wf_push & ~wf_pop)      wf_cnt <= wf_cnt + 3'd1;
            else if (~wf_push & wf_pop) wf_cnt <= wf_cnt - 3'd1;

            // read FIFO
            if (rf_push) begin
                rf_mem[rf_wp] <= rx;
                rf_wp <= rf_wp + 2'd1;
            end
            if (rf_pop) rf_rp <= rf_rp + 2'd1;
            if (rf_push & ~rf_pop)      rf_cnt <= rf_cnt + 3'd1;
            else if (~rf_push & rf_pop) rf_cnt <= rf_cnt - 3'd1;

            // flags
            if (acc & we_i & (adr_i == 2'd1)) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end
            if (spdr_wr & spe & wf_full) wcol <= 1'b1;

            // engine
            case (state)
                IDLE: begin
                    if (wf_pop) begin
                        state <= RUN;
                        cnt   <= 12'd0;
                        ec    <= 5'd0;
                        sck_r <= cpol;
                        if (cpha) begin
                            tx <= wf_mem[wf_rp];
                        end else begin
                            mosi_r <= wf_mem[wf_rp][7];
                            tx     <= {wf_mem[wf_rp][6:0], 1'b0};
                        end
                    end
                end
                RUN: begin
                    if (tick) begin
                        cnt <= 12'd0;
                        if (ec == 5'd16) begin
                            state <= IDLE;
                            ec    <= 5'd0;
                            if (tcnt == sper[7:6]) begin
                                spif <= 1'b1;
                                tcnt <= 2'd0;
                            end else begin
                                tcnt <= tcnt + 2'd1;
                            end
                        end else begin
                            ec    <= n_tick;
                            sck_r <= ~sck_r;
                            // output bit
                            if (n_tick < 5'd16 && (cpha ? n_tick[0] : ~n_tick[0])) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            // sample bit
                            if (cpha ? ~n_tick[0] : n_tick[0])
                                rx <= {rx[6:0], miso_i};
                        end
                    end else begin
                        cnt <= cnt + 12'd1;
                    end
                end
                default: state <= IDLE;
            endcase

            // disabled state
            if (!spe) begin
                state  <= IDLE;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                wf_wp  <= 2'd0;
                wf_rp  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_wp  <= 2'd0;
                rf_rp  <= 2'd0;
                rf_cnt <= 3'd0;
                tcnt   <= 2'd0;
                cnt    <= 12'd0;
                ec     <= 5'd0;
            end
        end
    end

endmodule
