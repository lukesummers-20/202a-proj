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
    logic [1:0] spif_cnt;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx;
    logic        sck_r, mosi_r;

    logic spe, spie, cpol, cpha;
    logic [1:0] icnt;
    logic [3:0] rate;
    logic [10:0] half;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'd0:  half = 11'd0;
            4'd1:  half = 11'd1;
            4'd2:  half = 11'd3;
            4'd3:  half = 11'd15;
            4'd4:  half = 11'd31;
            4'd5:  half = 11'd7;
            4'd6:  half = 11'd63;
            4'd7:  half = 11'd127;
            4'd8:  half = 11'd255;
            4'd9:  half = 11'd511;
            4'd10: half = 11'd1023;
            4'd11: half = 11'd2047;
            default: half = 11'd2047;
        endcase
    end

    logic bus_acc, wr, rd;
    logic wf_full, wf_empty, rf_full, rf_empty;
    logic wf_push, wcol_set, start, rf_pop;
    logic edge_tick, last_edge, sample_now, shift_now;
    logic [7:0] rx_next;
    logic [7:0] byte_w;

    assign bus_acc = cyc_i & stb_i & ~ack_o;
    assign wr = bus_acc & we_i;
    assign rd = bus_acc & ~we_i;

    assign wf_full  = (wcnt == 3'd4);
    assign wf_empty = (wcnt == 3'd0);
    assign rf_full  = (rcnt == 3'd4);
    assign rf_empty = (rcnt == 3'd0);

    assign wf_push  = wr & (adr_i == 2'd2) & spe & ~wf_full;
    assign wcol_set = wr & (adr_i == 2'd2) & spe & wf_full;
    assign start    = spe & (state == S_IDLE) & ~wf_empty;
    assign rf_pop   = rd & (adr_i == 2'd2) & ~rf_empty;

    assign edge_tick  = (state == S_RUN) & (cnt == 11'd0);
    assign last_edge  = edge_tick & (ecnt == 4'd15);
    assign sample_now = edge_tick & (cpha ? ecnt[0] : ~ecnt[0]);
    assign shift_now  = edge_tick & (cpha ? ~ecnt[0] : ecnt[0]);
    assign rx_next    = sample_now ? {rx[6:0], miso_i} : rx;
    assign byte_w     = wmem[wrp];

    assign sck_o  = spe ? sck_r : 1'b0;
    assign mosi_o = mosi_r;
    assign inta_o = spif & spie & spe;

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wf_push) wmem[wwp] <= dat_i;
        if (spe & last_edge) rmem[rwp] <= rx_next;
    end

    logic [7:0] spsr_val;
    assign spsr_val = {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            spcr     <= 8'h10;
            sper     <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            spif_cnt <= 2'd0;
            wwp      <= 2'd0;
            wrp      <= 2'd0;
            rwp      <= 2'd0;
            rrp      <= 2'd0;
            wcnt     <= 3'd0;
            rcnt     <= 3'd0;
            cnt      <= 11'd0;
            ecnt     <= 4'd0;
            tx       <= 8'h00;
            rx       <= 8'h00;
            sck_r    <= 1'b0;
            mosi_r   <= 1'b0;
            state    <= S_IDLE;
        end else begin
            ack_o <= bus_acc;

            if (wr) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr_val;
                    2'd2: dat_o <= rmem[rrp];
                    2'd3: dat_o <= sper;
                endcase
            end

            if (!spe) begin
                wcnt     <= 3'd0;
                rcnt     <= 3'd0;
                wwp      <= 2'd0;
                wrp      <= 2'd0;
                rwp      <= 2'd0;
                rrp      <= 2'd0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
                spif_cnt <= 2'd0;
                state    <= S_IDLE;
                sck_r    <= 1'b0;
                ecnt     <= 4'd0;
                cnt      <= 11'd0;
            end else begin
                // write FIFO
                case ({wf_push, start})
                    2'b10: wcnt <= wcnt + 3'd1;
                    2'b01: wcnt <= wcnt - 3'd1;
                    default: ;
                endcase
                if (wf_push) wwp <= wwp + 2'd1;
                if (start)   wrp <= wrp + 2'd1;

                // read FIFO
                case ({last_edge, rf_pop})
                    2'b10: rcnt <= rcnt + 3'd1;
                    2'b01: rcnt <= rcnt - 3'd1;
                    default: ;
                endcase
                if (last_edge) rwp <= rwp + 2'd1;
                if (rf_pop)    rrp <= rrp + 2'd1;

                // WCOL
                if (wcol_set)
                    wcol <= 1'b1;
                else if (wr && adr_i == 2'd1 && dat_i[6])
                    wcol <= 1'b0;

                // SPIF
                if (last_edge) begin
                    if (spif_cnt == icnt) begin
                        spif_cnt <= 2'd0;
                        spif     <= 1'b1;
                    end else begin
                        spif_cnt <= spif_cnt + 2'd1;
                        if (wr && adr_i == 2'd1 && dat_i[7]) spif <= 1'b0;
                    end
                end else if (wr && adr_i == 2'd1 && dat_i[7]) begin
                    spif <= 1'b0;
                end

                // engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (start) begin
                            if (cpha) begin
                                tx <= byte_w;
                            end else begin
                                mosi_r <= byte_w[7];
                                tx     <= {byte_w[6:0], 1'b0};
                            end
                            cnt   <= half;
                            ecnt  <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            cnt   <= half;
                            sck_r <= ~sck_r;
                            ecnt  <= ecnt + 4'd1;
                            rx    <= rx_next;
                            if (shift_now) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (last_edge) state <= S_IDLE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
