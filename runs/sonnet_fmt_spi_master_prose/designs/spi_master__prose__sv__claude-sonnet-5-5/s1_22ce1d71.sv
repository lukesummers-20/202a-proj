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

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wrp_w, wrp_r, rrp_w, rrp_r;
    logic [2:0] wcount, rcount;

    logic [7:0]  tx, rx;
    logic [10:0] cnt;
    logic [3:0]  ph;
    logic [1:0]  tcount;

    logic spe, cpol, cpha, spie;
    logic [1:0] icnt;
    logic [3:0] rate;
    logic [10:0] tc;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'd0:    tc = 11'd0;
            4'd1:    tc = 11'd1;
            4'd2:    tc = 11'd3;
            4'd3:    tc = 11'd15;
            4'd4:    tc = 11'd31;
            4'd5:    tc = 11'd7;
            4'd6:    tc = 11'd63;
            4'd7:    tc = 11'd127;
            4'd8:    tc = 11'd255;
            4'd9:    tc = 11'd511;
            4'd10:   tc = 11'd1023;
            default: tc = 11'd2047;
        endcase
    end

    logic acc, wr_spdr, w_push, w_pop, r_pop, r_push;
    logic wfull, wempty, rfull, rempty;

    assign wfull  = (wcount == 3'd4);
    assign wempty = (wcount == 3'd0);
    assign rfull  = (rcount == 3'd4);
    assign rempty = (rcount == 3'd0);

    assign acc     = cyc_i & stb_i & ~ack_o;
    assign wr_spdr = acc & we_i & (adr_i == 2'd2) & spe;
    assign w_push  = wr_spdr & ~wfull;
    assign w_pop   = (state == S_IDLE) & spe & ~wempty;
    assign r_pop   = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    assign r_push  = (state == S_DONE) & spe & ~rfull;

    assign inta_o = spif & spie;

    logic [7:0] rd_val;
    always_comb begin
        case (adr_i)
            2'd0:    rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rd_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rd_val = rmem[rrp_r];
            default: rd_val = sper;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wrp_w  <= 2'd0;
            wrp_r  <= 2'd0;
            rrp_w  <= 2'd0;
            rrp_r  <= 2'd0;
            wcount <= 3'd0;
            rcount <= 3'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            cnt    <= 11'd0;
            ph     <= 4'd0;
            tcount <= 2'd0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= acc;

            // ---------------- core ----------------
            if (!spe) begin
                state  <= S_IDLE;
                sck_o  <= 1'b0;
                wrp_w  <= 2'd0;
                wrp_r  <= 2'd0;
                rrp_w  <= 2'd0;
                rrp_r  <= 2'd0;
                wcount <= 3'd0;
                rcount <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcount <= 2'd0;
                cnt    <= 11'd0;
                ph     <= 4'd0;
            end else begin
                // FIFO bookkeeping
                if (w_push) begin
                    wmem[wrp_w] <= dat_i;
                    wrp_w <= wrp_w + 2'd1;
                end
                if (w_pop) wrp_r <= wrp_r + 2'd1;
                wcount <= wcount + {2'b00, w_push} - {2'b00, w_pop};

                if (r_push) begin
                    rmem[rrp_w] <= rx;
                    rrp_w <= rrp_w + 2'd1;
                end
                if (r_pop) rrp_r <= rrp_r + 2'd1;
                rcount <= rcount + {2'b00, r_push} - {2'b00, r_pop};

                // flags from bus
                if (wr_spdr & wfull) wcol <= 1'b1;
                if (acc & we_i & (adr_i == 2'd1)) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end

                // transfer engine
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        cnt   <= 11'd0;
                        ph    <= 4'd0;
                        if (!wempty) begin
                            rx <= 8'h00;
                            if (!cpha) begin
                                mosi_o <= wmem[wrp_r][7];
                                tx     <= {wmem[wrp_r][6:0], 1'b0};
                            end else begin
                                tx     <= wmem[wrp_r];
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == tc) begin
                            cnt   <= 11'd0;
                            sck_o <= ~sck_o;
                            ph    <= ph + 4'd1;
                            if (ph[0] == cpha) begin
                                rx <= {rx[6:0], miso_i};
                            end else begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (ph == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_DONE
                        sck_o <= cpol;
                        state <= S_IDLE;
                        if (tcount == icnt) begin
                            spif   <= 1'b1;
                            tcount <= 2'd0;
                        end else begin
                            tcount <= tcount + 2'd1;
                        end
                    end
                endcase
            end

            // ---------------- bus register access ----------------
            if (acc) begin
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    if (adr_i == 2'd3) sper <= dat_i;
                end else begin
                    dat_o <= rd_val;
                end
            end
        end
    end

endmodule
