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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} st_t;
    st_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [7:0]  tx, rx;
    logic        mosi_r, sck_r;
    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [1:0]  blk;

    logic spe, cpol, cpha;
    logic wfull, wempty, rfull, rempty;
    logic acc, w_push, w_pop, r_pop;
    logic [10:0] half;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign acc    = cyc_i & stb_i & ~ack_o;
    assign w_push = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign w_pop  = (state == S_IDLE) & spe & ~wempty;
    assign r_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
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
            default: half = 11'd0;
        endcase
    end

    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    always_comb begin
        inta_o = spif & spcr[7];
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wwp    <= 2'd0;
            wrp    <= 2'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            wcnt   <= 3'd0;
            rcnt   <= 3'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            mosi_r <= 1'b0;
            sck_r  <= 1'b0;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            blk    <= 2'd0;
            state  <= S_IDLE;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= acc;

            // bus reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr | 8'h10;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_o <= rmem[rrp];
                    2'd3: dat_o <= sper;
                endcase
            end

            // bus register writes
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            // FIFO operations from bus
            if (w_push) begin
                wmem[wwp] <= dat_i;
                wwp <= wwp + 2'd1;
            end
            if (acc && we_i && adr_i == 2'd2 && spe && wfull)
                wcol <= 1'b1;
            if (r_pop)
                rrp <= rrp + 2'd1;

            if (!spe) begin
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                blk   <= 2'd0;
                state <= S_IDLE;
                sck_r <= 1'b0;
            end else begin
                wcnt <= wcnt + {2'b00, w_push} - {2'b00, w_pop};
                rcnt <= rcnt + {2'b00, (state == S_DONE)} - {2'b00, r_pop};

                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (!wempty) begin
                            wrp  <= wrp + 2'd1;
                            if (cpha) begin
                                tx <= wmem[wrp];
                            end else begin
                                mosi_r <= wmem[wrp][7];
                                tx     <= {wmem[wrp][6:0], 1'b0};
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
                            if (!ecnt[0]) begin
                                // leading edge
                                if (!cpha) rx <= {rx[6:0], miso_i};
                                else begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge
                                if (cpha) rx <= {rx[6:0], miso_i};
                                else begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end
                            if (ecnt == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    S_DONE: begin
                        rmem[rwp] <= rx;
                        rwp <= rwp + 2'd1;
                        if (blk == sper[7:6]) begin
                            blk  <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            blk <= blk + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
