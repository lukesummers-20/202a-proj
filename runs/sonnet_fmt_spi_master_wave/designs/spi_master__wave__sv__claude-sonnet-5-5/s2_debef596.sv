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

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic       spe, spie, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] rate;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    logic [10:0] half_m1;
    always_comb begin
        case (rate)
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

    // FIFOs
    logic [7:0] wf_mem [4];
    logic [7:0] rf_mem [4];
    logic [1:0] wf_wp, wf_rp, rf_wp, rf_rp;
    logic [2:0] wf_cnt, rf_cnt;

    // core registers
    logic [10:0] cnt;
    logic [3:0]  ec;
    logic        ph;
    logic [7:0]  tx_sh, rx_sh;
    logic [1:0]  tcnt;

    // control signals
    logic       access, wr_spdr, rd_spdr, wf_push, wcol_set, rf_pop;
    logic       wf_pop, tick, last, rf_push;
    logic [7:0] rx_byte;
    logic [7:0] spsr_rd;

    always_comb begin
        access   = cyc_i & stb_i & ~ack_o;
        wr_spdr  = access & we_i & (adr_i == 2'd2) & spe;
        rd_spdr  = access & ~we_i & (adr_i == 2'd2);
        wf_push  = wr_spdr & (wf_cnt != 3'd4);
        wcol_set = wr_spdr & (wf_cnt == 3'd4);
        rf_pop   = rd_spdr & (rf_cnt != 3'd0);
        wf_pop   = spe & (state == S_IDLE) & (wf_cnt != 3'd0);
        tick     = spe & (state == S_RUN) & (cnt == half_m1);
        last     = tick & (ec == 4'd15);
        rf_push  = last & (rf_cnt != 3'd4);
        rx_byte  = cpha ? {rx_sh[6:0], miso_i} : rx_sh;
        spsr_rd  = {spif, wcol, 2'b00, (wf_cnt == 3'd4), (wf_cnt == 3'd0),
                    (rf_cnt == 3'd4), (rf_cnt == 3'd0)};
    end

    // memories without reset
    always_ff @(posedge clk_i) begin
        if (wf_push) wf_mem[wf_wp] <= dat_i;
        if (rf_push) rf_mem[rf_wp] <= rx_byte;
    end

    assign sck_o  = spe ? (cpol ^ ph) : 1'b0;
    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            mosi_o <= 1'b0;
            state  <= S_IDLE;
            wf_wp  <= 2'd0;
            wf_rp  <= 2'd0;
            rf_wp  <= 2'd0;
            rf_rp  <= 2'd0;
            wf_cnt <= 3'd0;
            rf_cnt <= 3'd0;
            cnt    <= 11'd0;
            ec     <= 4'd0;
            ph     <= 1'b0;
            tx_sh  <= 8'h00;
            rx_sh  <= 8'h00;
            tcnt   <= 2'd0;
        end else begin
            ack_o <= access;

            // bus reads
            if (access && !we_i) begin
                case (adr_i)
                    2'd0:    dat_o <= spcr | 8'h10;
                    2'd1:    dat_o <= spsr_rd;
                    2'd2:    dat_o <= rf_mem[rf_rp];
                    default: dat_o <= sper;
                endcase
            end

            // bus writes to config registers
            if (access && we_i) begin
                if (adr_i == 2'd0) spcr <= dat_i;
                if (adr_i == 2'd3) sper <= dat_i;
            end

            if (!spe) begin
                wf_wp  <= 2'd0;
                wf_rp  <= 2'd0;
                rf_wp  <= 2'd0;
                rf_rp  <= 2'd0;
                wf_cnt <= 3'd0;
                rf_cnt <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcnt   <= 2'd0;
                state  <= S_IDLE;
                ph     <= 1'b0;
                cnt    <= 11'd0;
                ec     <= 4'd0;
            end else begin
                // write FIFO
                if (wf_push) wf_wp <= wf_wp + 2'd1;
                if (wf_pop)  wf_rp <= wf_rp + 2'd1;
                case ({wf_push, wf_pop})
                    2'b10:   wf_cnt <= wf_cnt + 3'd1;
                    2'b01:   wf_cnt <= wf_cnt - 3'd1;
                    default: wf_cnt <= wf_cnt;
                endcase

                // read FIFO
                if (rf_push) rf_wp <= rf_wp + 2'd1;
                if (rf_pop)  rf_rp <= rf_rp + 2'd1;
                case ({rf_push, rf_pop})
                    2'b10:   rf_cnt <= rf_cnt + 3'd1;
                    2'b01:   rf_cnt <= rf_cnt - 3'd1;
                    default: rf_cnt <= rf_cnt;
                endcase

                // flags
                if (access && we_i && adr_i == 2'd1 && dat_i[7]) spif <= 1'b0;
                if (access && we_i && adr_i == 2'd1 && dat_i[6]) wcol <= 1'b0;
                if (wcol_set) wcol <= 1'b1;
                if (last) begin
                    if (tcnt == icnt) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end

                // transfer FSM
                case (state)
                    S_IDLE: begin
                        if (wf_pop) begin
                            if (cpha) begin
                                tx_sh <= wf_mem[wf_rp];
                            end else begin
                                mosi_o <= wf_mem[wf_rp][7];
                                tx_sh  <= {wf_mem[wf_rp][6:0], 1'b0};
                            end
                            cnt   <= 11'd0;
                            ec    <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt <= 11'd0;
                            ph  <= ~ph;
                            ec  <= ec + 4'd1;
                            if (!ec[0]) begin
                                // leading edge
                                if (cpha) begin
                                    mosi_o <= tx_sh[7];
                                    tx_sh  <= {tx_sh[6:0], 1'b0};
                                end else begin
                                    rx_sh <= {rx_sh[6:0], miso_i};
                                end
                            end else begin
                                // trailing edge
                                if (cpha) begin
                                    rx_sh <= {rx_sh[6:0], miso_i};
                                end else if (ec != 4'd15) begin
                                    mosi_o <= tx_sh[7];
                                    tx_sh  <= {tx_sh[6:0], 1'b0};
                                end
                            end
                            if (ec == 4'd15) state <= S_IDLE;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
