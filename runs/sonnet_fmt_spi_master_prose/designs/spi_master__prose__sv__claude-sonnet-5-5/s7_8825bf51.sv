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

    state_t      state;
    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [7:0]  wmem [0:3];
    logic [7:0]  rmem [0:3];
    logic [1:0]  wwp, wrp, rwp, rrp;
    logic [2:0]  wcount, rcount;
    logic [7:0]  tx, rx;
    logic [10:0] cnt;
    logic [3:0]  ec;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha, spie;
    logic [3:0] rate;
    logic [1:0] icnt;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};
    assign icnt = sper[7:6];

    logic [10:0] limit;
    always_comb begin
        case (rate)
            4'd0:    limit = 11'd0;
            4'd1:    limit = 11'd1;
            4'd2:    limit = 11'd3;
            4'd3:    limit = 11'd15;
            4'd4:    limit = 11'd31;
            4'd5:    limit = 11'd7;
            4'd6:    limit = 11'd63;
            4'd7:    limit = 11'd127;
            4'd8:    limit = 11'd255;
            4'd9:    limit = 11'd511;
            4'd10:   limit = 11'd1023;
            4'd11:   limit = 11'd2047;
            default: limit = 11'd0;
        endcase
    end

    logic fire, wfull, wempty, rfull, rempty;
    assign fire   = cyc_i & stb_i & ~ack_o;
    assign wfull  = (wcount == 3'd4);
    assign wempty = (wcount == 3'd0);
    assign rfull  = (rcount == 3'd4);
    assign rempty = (rcount == 3'd0);

    logic wr_spdr, rd_spdr, start, tick, last_tick, leading, sample_now, mosi_upd;
    logic [7:0] rx_next;
    assign wr_spdr   = fire & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign rd_spdr   = fire & ~we_i & (adr_i == 2'd2);
    assign start     = (state == S_IDLE) & spe & ~wempty;
    assign tick      = (state == S_RUN) & (cnt == limit);
    assign last_tick = tick & (ec == 4'd15);
    assign leading   = ~ec[0];
    assign sample_now = tick & (cpha ? ~leading : leading);
    assign mosi_upd   = tick & (cpha ? leading : (~leading & (ec != 4'd15)));
    assign rx_next   = sample_now ? {rx[6:0], miso_i} : rx;

    logic [7:0] wdata;
    assign wdata = wmem[wrp];

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wr_spdr) wmem[wwp] <= dat_i;
        if (last_tick) rmem[rwp] <= rx_next;
    end

    logic [7:0] spsr;
    assign spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wwp    <= 2'd0;
            wrp    <= 2'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            wcount <= 3'd0;
            rcount <= 3'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            cnt    <= 11'd0;
            ec     <= 4'd0;
            tcnt   <= 2'd0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= fire;

            // register reads
            if (fire && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr | 8'h10;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rmem[rrp];
                    default: dat_o <= sper;
                endcase
            end

            // register writes
            if (fire && we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                wwp    <= 2'd0;
                wrp    <= 2'd0;
                rwp    <= 2'd0;
                rrp    <= 2'd0;
                wcount <= 3'd0;
                rcount <= 3'd0;
                state  <= S_IDLE;
                cnt    <= 11'd0;
                ec     <= 4'd0;
                tcnt   <= 2'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                sck_o  <= 1'b0;
            end else begin
                // flag clears
                if (fire && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (fire && we_i && adr_i == 2'd2 && wfull) wcol <= 1'b1;

                // write FIFO
                if (wr_spdr) wwp <= wwp + 2'd1;
                if (start)   wrp <= wrp + 2'd1;
                wcount <= wcount + {2'b00, wr_spdr} - {2'b00, start};

                // read FIFO
                if (last_tick) rwp <= rwp + 2'd1;
                if (rd_spdr)   rrp <= rrp + 2'd1;
                rcount <= rcount + {2'b00, last_tick} - {2'b00, rd_spdr};

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        cnt   <= 11'd0;
                        ec    <= 4'd0;
                        if (start) begin
                            state <= S_RUN;
                            if (cpha) begin
                                tx <= wdata;
                            end else begin
                                mosi_o <= wdata[7];
                                tx     <= {wdata[6:0], 1'b0};
                            end
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= 11'd0;
                            sck_o <= ~sck_o;
                            ec    <= ec + 4'd1;
                            rx    <= rx_next;
                            if (mosi_upd) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (ec == 4'd15) begin
                                state <= S_IDLE;
                                if (tcnt == icnt) begin
                                    tcnt <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    tcnt <= tcnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

    assign inta_o = spif & spie;

endmodule
