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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} st_t;

    st_t        st;
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [7:0] tx, rx;
    logic [10:0] cnt;
    logic [3:0] e;
    logic [1:0] tcnt;
    logic       sck_q;

    logic       spe, cpol, cpha;
    logic [10:0] hpm1;
    logic       access, bus_wr_spdr, bus_rd_spdr, bus_wr_spsr;
    logic       wfull, wpush, wcol_set, wpop, rpush, rpop;
    logic       leading, edge_now, complete;
    logic [7:0] whead;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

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
            default: hpm1 = 11'd0;
        endcase
    end

    assign access      = cyc_i & stb_i & ~ack_o;
    assign bus_wr_spdr = access & we_i & (adr_i == 2'd2) & spe;
    assign bus_rd_spdr = access & ~we_i & (adr_i == 2'd2);
    assign bus_wr_spsr = access & we_i & (adr_i == 2'd1);
    assign wfull       = (wcnt == 3'd4);
    assign wpush       = bus_wr_spdr & ~wfull;
    assign wcol_set    = bus_wr_spdr & wfull;
    assign wpop        = spe & (st == S_IDLE) & (wcnt != 3'd0);
    assign whead       = wmem[wrp];
    assign rpop        = bus_rd_spdr & (rcnt != 3'd0);
    assign leading     = ~e[0];
    assign edge_now    = (st == S_RUN) & (cnt == hpm1);
    assign rpush       = spe & (st == S_FIN) & (cnt == hpm1);
    assign complete    = rpush;

    assign sck_o  = spe ? ((st == S_IDLE) ? cpol : sck_q) : 1'b0;
    assign inta_o = spif & spcr[7];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            st    <= S_IDLE;
            spcr  <= 8'h10;
            sper  <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            tx    <= 8'h00;
            rx    <= 8'h00;
            cnt   <= 11'd0;
            e     <= 4'd0;
            tcnt  <= 2'd0;
            sck_q <= 1'b0;
            mosi_o <= 1'b0;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= access;

            // register writes
            if (access && we_i) begin
                if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                if (adr_i == 2'd3) sper <= dat_i;
            end

            // register reads
            if (access && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                                    (rcnt == 3'd4), (rcnt == 3'd0)};
                    2'd2: dat_o <= rmem[rrp];
                    default: dat_o <= sper;
                endcase
            end

            if (!spe) begin
                st    <= S_IDLE;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                cnt   <= 11'd0;
                e     <= 4'd0;
                tcnt  <= 2'd0;
                sck_q <= 1'b0;
            end else begin
                // write FIFO
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wpop) wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx;
                    rwp <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                // flags
                if (wcol_set) wcol <= 1'b1;
                else if (bus_wr_spsr && dat_i[6]) wcol <= 1'b0;

                if (complete) begin
                    if (tcnt == sper[7:6]) begin
                        spif <= 1'b1;
                        tcnt <= 2'd0;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
                if (!(complete && (tcnt == sper[7:6])) && bus_wr_spsr && dat_i[7])
                    spif <= 1'b0;

                // engine
                case (st)
                    S_IDLE: begin
                        if (wcnt != 3'd0) begin
                            st    <= S_RUN;
                            cnt   <= 11'd0;
                            e     <= 4'd0;
                            sck_q <= cpol;
                            if (!cpha) begin
                                mosi_o <= whead[7];
                                tx     <= {whead[6:0], 1'b0};
                            end else begin
                                tx     <= whead;
                            end
                        end
                    end
                    S_RUN: begin
                        if (cnt == hpm1) begin
                            cnt   <= 11'd0;
                            sck_q <= ~sck_q;
                            e     <= e + 4'd1;
                            if ((leading && !cpha) || (!leading && cpha))
                                rx <= {rx[6:0], miso_i};
                            if ((!leading && !cpha) || (leading && cpha)) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (e == 4'd15) st <= S_FIN;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_FIN
                        if (cnt == hpm1) begin
                            cnt <= 11'd0;
                            st  <= S_IDLE;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
