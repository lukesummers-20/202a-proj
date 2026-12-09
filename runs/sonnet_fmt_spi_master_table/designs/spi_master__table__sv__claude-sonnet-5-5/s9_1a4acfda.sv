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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_GAP} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [10:0] cnt;
    logic [3:0]  kcnt;
    logic [1:0]  blk;
    logic [7:0]  tx_sr, rx_sr;
    logic        sck_r;

    logic spe, cpol, cpha;
    logic access, wr_spdr, rd_spdr, tick, can_start, wpop, wpush, rpush, complete;
    logic wfull, wempty, rfull, rempty;
    logic [10:0] reload;
    logic [7:0]  rdata;
    logic [7:0]  rx_data;

    assign spe   = spcr[6];
    assign cpol  = spcr[3];
    assign cpha  = spcr[2];
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign access  = cyc_i & stb_i & ~ack_o;
    assign wr_spdr = access & we_i & (adr_i == 2'd2) & spe;
    assign rd_spdr = access & ~we_i & (adr_i == 2'd2) & ~rempty;
    assign wpush   = wr_spdr & ~wfull;

    assign tick      = (cnt == 11'd0) & (state != S_IDLE);
    assign can_start = spe & ~wempty;
    assign wpop      = ((state == S_IDLE) & can_start) |
                       ((state == S_GAP) & tick & can_start);
    assign complete  = (state == S_RUN) & tick & (kcnt == 4'd15);
    assign rpush     = complete & (~rfull | rd_spdr);

    assign rx_data = cpha ? {rx_sr[6:0], miso_i} : rx_sr;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:  reload = 11'd0;
            4'd1:  reload = 11'd1;
            4'd2:  reload = 11'd3;
            4'd3:  reload = 11'd15;
            4'd4:  reload = 11'd31;
            4'd5:  reload = 11'd7;
            4'd6:  reload = 11'd63;
            4'd7:  reload = 11'd127;
            4'd8:  reload = 11'd255;
            4'd9:  reload = 11'd511;
            4'd10: reload = 11'd1023;
            4'd11: reload = 11'd2047;
            default: reload = 11'd0;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0: rdata = spcr;
            2'd1: rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2: rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    assign inta_o = spif & spcr[7];
    assign sck_o  = spe ? sck_r : 1'b0;
    assign mosi_o = tx_sr[7];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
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
            cnt   <= 11'd0;
            kcnt  <= 4'd0;
            blk   <= 2'd0;
            tx_sr <= 8'h00;
            rx_sr <= 8'h00;
            sck_r <= 1'b0;
            state <= S_IDLE;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= access;

            if (access) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end
            end

            if (!spe) begin
                spif  <= 1'b0;
                wcol  <= 1'b0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                cnt   <= 11'd0;
                kcnt  <= 4'd0;
                blk   <= 2'd0;
                sck_r <= 1'b0;
                state <= S_IDLE;
            end else begin
                // write FIFO push
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wr_spdr & wfull) wcol <= 1'b1;
                if (wpop) wrp <= wrp + 2'd1;
                case ({wpush, wpop})
                    2'b10: wcnt <= wcnt + 3'd1;
                    2'b01: wcnt <= wcnt - 3'd1;
                    default: ;
                endcase

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx_data;
                    rwp <= rwp + 2'd1;
                end
                if (rd_spdr) rrp <= rrp + 2'd1;
                case ({rpush, rd_spdr})
                    2'b10: rcnt <= rcnt + 3'd1;
                    2'b01: rcnt <= rcnt - 3'd1;
                    default: ;
                endcase

                // SPIF block counting
                if (complete) begin
                    if (blk == sper[7:6]) begin
                        spif <= 1'b1;
                        blk  <= 2'd0;
                    end else begin
                        blk <= blk + 2'd1;
                    end
                end

                // transfer engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (can_start) begin
                            tx_sr <= wmem[wrp];
                            cnt   <= reload;
                            kcnt  <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= reload;
                            sck_r <= ~sck_r;
                            kcnt  <= kcnt + 4'd1;
                            if (!cpha) begin
                                if (!kcnt[0]) rx_sr <= {rx_sr[6:0], miso_i};
                                else          tx_sr <= {tx_sr[6:0], 1'b0};
                            end else begin
                                if (kcnt[0])  rx_sr <= {rx_sr[6:0], miso_i};
                                else if (kcnt != 4'd0) tx_sr <= {tx_sr[6:0], 1'b0};
                            end
                            if (kcnt == 4'd15) state <= S_GAP;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    S_GAP: begin
                        sck_r <= cpol;
                        if (tick) begin
                            if (can_start) begin
                                tx_sr <= wmem[wrp];
                                cnt   <= reload;
                                kcnt  <= 4'd0;
                                state <= S_RUN;
                            end else begin
                                state <= S_IDLE;
                            end
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
