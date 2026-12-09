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

    typedef struct packed {
        logic       spie;
        logic       spe;
        logic       rsv;
        logic       mstr;
        logic       cpol;
        logic       cpha;
        logic [1:0] spr;
    } spcr_t;

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_XFER = 1'b1} state_t;

    spcr_t      spcr;
    logic [7:0] sper;
    logic       spif, wcol;

    // FIFOs
    logic [7:0] wmem [4];
    logic [1:0] wwp, wrp;
    logic [2:0] wcnt;
    logic [7:0] rmem [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    logic wfull, wempty, rfull, rempty;
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    // engine
    state_t     state;
    logic [11:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  txs, rxs;
    logic [1:0]  icnt_cnt;
    logic [11:0] div;

    // bus decode
    logic acc, wr, rd;
    assign acc = cyc_i & stb_i & ~ack_o;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    logic wpush, wpop, rpush, rpop;
    logic [7:0] rx_byte;
    logic xfer_done;

    always_comb begin
        case ({sper[1:0], spcr.spr})
            4'd0:  div = 12'd0;
            4'd1:  div = 12'd1;
            4'd2:  div = 12'd3;
            4'd3:  div = 12'd15;
            4'd4:  div = 12'd31;
            4'd5:  div = 12'd7;
            4'd6:  div = 12'd63;
            4'd7:  div = 12'd127;
            4'd8:  div = 12'd255;
            4'd9:  div = 12'd511;
            4'd10: div = 12'd1023;
            default: div = 12'd2047;
        endcase
    end

    assign wpush     = wr && (adr_i == 2'd2) && spcr.spe && !wfull;
    assign wpop      = (state == S_IDLE) && spcr.spe && !wempty;
    assign rpop      = rd && (adr_i == 2'd2) && !rempty;
    assign xfer_done = spcr.spe && (state == S_XFER) && (cnt == 12'd0) &&
                       (ecnt == 4'd15);
    assign rpush     = xfer_done && !rfull;
    assign rx_byte   = {rxs[6:0], miso_i};

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            inta_o   <= 1'b0;
            spcr     <= 8'h10;
            sper     <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            wwp      <= '0; wrp <= '0; wcnt <= '0;
            rwp      <= '0; rrp <= '0; rcnt <= '0;
            state    <= S_IDLE;
            cnt      <= '0;
            ecnt     <= '0;
            txs      <= '0;
            rxs      <= '0;
            icnt_cnt <= '0;
            sck_o    <= 1'b0;
            mosi_o   <= 1'b0;
            for (int i = 0; i < 4; i++) begin
                wmem[i] <= 8'h00;
                rmem[i] <= 8'h00;
            end
        end else begin
            ack_o  <= cyc_i & stb_i & ~ack_o;
            inta_o <= spif & spcr.spie;

            // read data
            if (rd) begin
                case (adr_i)
                    2'd0: dat_o <= {spcr.spie, spcr.spe, spcr.rsv, 1'b1,
                                    spcr.cpol, spcr.cpha, spcr.spr};
                    2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_o <= rmem[rrp];
                    default: dat_o <= sper;
                endcase
            end

            // register writes
            if (wr) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spcr.spe) begin
                spif     <= 1'b0;
                wcol     <= 1'b0;
                wwp      <= '0; wrp <= '0; wcnt <= '0;
                rwp      <= '0; rrp <= '0; rcnt <= '0;
                state    <= S_IDLE;
                cnt      <= '0;
                ecnt     <= '0;
                icnt_cnt <= '0;
                sck_o    <= 1'b0;
            end else begin
                // status flags
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wr && adr_i == 2'd2 && wfull) wcol <= 1'b1;

                // write FIFO
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wpop) wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx_byte;
                    rwp <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                // engine
                case (state)
                    S_IDLE: begin
                        sck_o <= spcr.cpol;
                        if (wpop) begin
                            state <= S_XFER;
                            cnt   <= div;
                            ecnt  <= '0;
                            if (!spcr.cpha) begin
                                mosi_o <= wmem[wrp][7];
                                txs    <= {wmem[wrp][6:0], 1'b0};
                            end else begin
                                txs    <= wmem[wrp];
                            end
                        end
                    end
                    S_XFER: begin
                        if (cnt == 12'd0) begin
                            cnt   <= div;
                            sck_o <= ~sck_o;
                            ecnt  <= ecnt + 4'd1;
                            if (sck_o == spcr.cpol) begin
                                // leading edge
                                if (spcr.cpha) begin
                                    mosi_o <= txs[7];
                                    txs    <= {txs[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge
                                rxs <= rx_byte;
                                if (!spcr.cpha) begin
                                    mosi_o <= txs[7];
                                    txs    <= {txs[6:0], 1'b0};
                                end
                            end
                            if (ecnt == 4'd15) begin
                                state <= S_IDLE;
                                if (icnt_cnt == sper[7:6]) begin
                                    icnt_cnt <= '0;
                                    spif     <= 1'b1;
                                end else begin
                                    icnt_cnt <= icnt_cnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt - 12'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
