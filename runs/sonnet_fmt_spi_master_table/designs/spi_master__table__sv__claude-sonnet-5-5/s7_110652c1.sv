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

    typedef enum logic {IDLE = 1'b0, RUN = 1'b1} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [1:0] blkcnt;

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    // engine
    logic [10:0] cnt;
    logic [3:0]  edgecnt;
    logic [7:0]  tx, rx;
    logic        sck_r, mosi_r;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic wfull, wempty, rfull, rempty;
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    always_comb begin
        inta_o = spif & spcr[7];
    end

    // rate: half period minus one, in clk cycles
    logic [10:0] limit;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: limit = 11'd0;
            4'b0001: limit = 11'd1;
            4'b0010: limit = 11'd3;
            4'b0011: limit = 11'd15;
            4'b0100: limit = 11'd31;
            4'b0101: limit = 11'd7;
            4'b0110: limit = 11'd63;
            4'b0111: limit = 11'd127;
            4'b1000: limit = 11'd255;
            4'b1001: limit = 11'd511;
            4'b1010: limit = 11'd1023;
            4'b1011: limit = 11'd2047;
            default: limit = 11'd0;
        endcase
    end

    logic acc, wpush, rpop, wpop, tick, done;
    logic [7:0] rdata_final;
    logic [7:0] spsr;

    always_comb begin
        acc   = cyc_i & stb_i & ~ack_o;
        wpush = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
        rpop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
        wpop  = (state == IDLE) & spe & ~wempty;
        tick  = (state == RUN) & (cnt == limit);
        done  = tick & (edgecnt == 4'd15);
        rdata_final = cpha ? {rx[6:0], miso_i} : rx;
        spsr  = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
    end

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (spe && done) rmem[rwp] <= rdata_final;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            blkcnt  <= 2'd0;
            wwp     <= 2'd0;
            wrp     <= 2'd0;
            rwp     <= 2'd0;
            rrp     <= 2'd0;
            wcnt    <= 3'd0;
            rcnt    <= 3'd0;
            state   <= IDLE;
            cnt     <= 11'd0;
            edgecnt <= 4'd0;
            tx      <= 8'h00;
            rx      <= 8'h00;
            sck_r   <= 1'b0;
            mosi_r  <= 1'b0;
        end else begin
            ack_o <= acc;

            // register reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= spsr;
                    2'd2: dat_o <= rmem[rrp];
                    2'd3: dat_o <= sper;
                endcase
            end

            // register writes
            if (acc && we_i) begin
                if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                if (adr_i == 2'd3) sper <= dat_i;
            end

            if (!spe) begin
                wwp     <= 2'd0;
                wrp     <= 2'd0;
                rwp     <= 2'd0;
                rrp     <= 2'd0;
                wcnt    <= 3'd0;
                rcnt    <= 3'd0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                blkcnt  <= 2'd0;
                state   <= IDLE;
                cnt     <= 11'd0;
                edgecnt <= 4'd0;
                sck_r   <= 1'b0;
            end else begin
                // write FIFO
                if (wpush) wwp <= wwp + 2'd1;
                if (wpop)  wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                // read FIFO
                if (done) rwp <= rwp + 2'd1;
                if (rpop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, done} - {2'b00, rpop};

                // flag clears
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // WCOL set
                if (acc && we_i && adr_i == 2'd2 && wfull) wcol <= 1'b1;

                // engine
                case (state)
                    IDLE: begin
                        sck_r <= cpol;
                        if (wpop) begin
                            tx      <= wmem[wrp];
                            mosi_r  <= wmem[wrp][7];
                            state   <= RUN;
                            cnt     <= 11'd0;
                            edgecnt <= 4'd0;
                        end
                    end
                    RUN: begin
                        if (tick) begin
                            cnt     <= 11'd0;
                            edgecnt <= edgecnt + 4'd1;
                            sck_r   <= ~sck_r;
                            if (!edgecnt[0]) begin
                                // leading edge
                                if (cpha) begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end else begin
                                // trailing edge
                                if (cpha) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    mosi_r <= tx[6];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end
                            if (edgecnt == 4'd15) begin
                                state <= IDLE;
                                if (blkcnt == sper[7:6]) begin
                                    spif   <= 1'b1;
                                    blkcnt <= 2'd0;
                                end else begin
                                    blkcnt <= blkcnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
