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

    st_t        state;
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [10:0] cnt;
    logic [3:0]  idx;
    logic [7:0]  tx, rx;
    logic        sck_r;
    logic [1:0]  cntb;

    logic spe, cpol, cpha, spie;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [10:0] half_m1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:  half_m1 = 11'd0;
            4'd1:  half_m1 = 11'd1;
            4'd2:  half_m1 = 11'd3;
            4'd3:  half_m1 = 11'd15;
            4'd4:  half_m1 = 11'd31;
            4'd5:  half_m1 = 11'd7;
            4'd6:  half_m1 = 11'd63;
            4'd7:  half_m1 = 11'd127;
            4'd8:  half_m1 = 11'd255;
            4'd9:  half_m1 = 11'd511;
            4'd10: half_m1 = 11'd1023;
            default: half_m1 = 11'd2047;
        endcase
    end

    logic wempty, wfull, rempty, rfull;
    assign wempty = (wcnt == 3'd0);
    assign wfull  = (wcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);

    logic access, wr, rd, tick;
    logic wpush, wcol_set, wpop, rpop, rpush;
    assign access = cyc_i & stb_i & ~ack_o;
    assign wr     = access & we_i;
    assign rd     = access & ~we_i;
    assign tick   = (cnt == half_m1);
    assign wpush    = wr && (adr_i == 2'd2) && spe && !wfull;
    assign wcol_set = wr && (adr_i == 2'd2) && spe && wfull;
    assign wpop     = (state == S_IDLE) && spe && !wempty;
    assign rpop     = rd && (adr_i == 2'd2) && !rempty;
    assign rpush    = (state == S_FIN) && tick && !rfull;

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    logic is_sample, is_shift;
    assign is_sample = cpha ? idx[0] : ~idx[0];
    assign is_shift  = cpha ? (~idx[0] && (idx != 4'd0)) : idx[0];

    assign mosi_o = tx[7];
    assign sck_o  = spe ? ((state != S_IDLE) ? sck_r : cpol) : 1'b0;
    assign inta_o = spif & spie;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state <= S_IDLE;
            spcr  <= 8'h10;
            sper  <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
            cnt <= 11'd0;
            idx <= 4'd0;
            tx <= 8'd0;
            rx <= 8'd0;
            sck_r <= 1'b0;
            cntb <= 2'd0;
            ack_o <= 1'b0;
            dat_o <= 8'd0;
        end else begin
            ack_o <= access;
            if (access) dat_o <= rdata;

            if (wr) begin
                if (adr_i == 2'd0) spcr <= dat_i;
                if (adr_i == 2'd3) sper <= dat_i;
            end

            if (!spe) begin
                state <= S_IDLE;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
                cnt <= 11'd0;
                idx <= 4'd0;
                sck_r <= 1'b0;
                cntb <= 2'd0;
            end else begin
                // status flag clears from the bus
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set) wcol <= 1'b1;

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

                // engine
                case (state)
                    S_IDLE: begin
                        if (wpop) begin
                            tx    <= wmem[wrp];
                            state <= S_RUN;
                            cnt   <= 11'd0;
                            idx   <= 4'd0;
                            sck_r <= cpol;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= 11'd0;
                            sck_r <= ~sck_r;
                            idx   <= idx + 4'd1;
                            if (is_sample) rx <= {rx[6:0], miso_i};
                            if (is_shift)  tx <= {tx[6:0], 1'b0};
                            if (idx == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_FIN
                        if (tick) begin
                            cnt   <= 11'd0;
                            state <= S_IDLE;
                            if (cntb == sper[7:6]) begin
                                cntb <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                cntb <= cntb + 2'd1;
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
