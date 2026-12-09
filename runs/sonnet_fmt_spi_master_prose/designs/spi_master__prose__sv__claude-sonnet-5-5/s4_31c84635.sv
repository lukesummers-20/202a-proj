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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [1:0] tcnt;

    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [7:0]  sh;
    logic [10:0] cnt, hm1;
    logic [3:0]  ecnt;

    logic acc, wr, rd, spe, spe_n;
    logic wfull, wempty, rfull, rempty;
    logic wpush, wpop, rpush, rpop;

    assign spe    = spcr[6];
    assign acc    = cyc_i & stb_i & ~ack_o;
    assign wr     = acc & we_i;
    assign rd     = acc & ~we_i;
    assign spe_n  = (wr && adr_i == 2'd0) ? dat_i[6] : spe;

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign wpush  = wr && (adr_i == 2'd2) && spe && !wfull;
    assign wpop   = (state == S_IDLE) && spe_n && !wempty;
    assign rpush  = (state == S_FIN);
    assign rpop   = rd && (adr_i == 2'd2);

    assign inta_o = spif & spcr[7];

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    hm1 = 11'd0;
            4'd1:    hm1 = 11'd1;
            4'd2:    hm1 = 11'd3;
            4'd3:    hm1 = 11'd15;
            4'd4:    hm1 = 11'd31;
            4'd5:    hm1 = 11'd7;
            4'd6:    hm1 = 11'd63;
            4'd7:    hm1 = 11'd127;
            4'd8:    hm1 = 11'd255;
            4'd9:    hm1 = 11'd511;
            4'd10:   hm1 = 11'd1023;
            4'd11:   hm1 = 11'd2047;
            default: hm1 = 11'd0;
        endcase
    end

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (rpush) rmem[rwp] <= sh;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            sck_o <= 1'b0;
            mosi_o <= 1'b0;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            tcnt  <= 2'd0;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
            sh    <= 8'h00;
            cnt   <= 11'd0;
            ecnt  <= 4'd0;
            state <= S_IDLE;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;

            if (wr && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (wr && adr_i == 2'd3) sper <= dat_i;

            if (rd) begin
                case (adr_i)
                    2'd0:    dat_o <= spcr;
                    2'd1:    dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2:    dat_o <= rmem[rrp];
                    default: dat_o <= sper;
                endcase
            end

            if (!spe_n) begin
                sck_o  <= 1'b0;
                mosi_o <= 1'b0;
                state  <= S_IDLE;
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
                spif <= 1'b0;
                wcol <= 1'b0;
                tcnt <= 2'd0;
                ecnt <= 4'd0;
                cnt  <= 11'd0;
            end else begin
                // FIFO bookkeeping
                if (wpush) wwp <= wwp + 2'd1;
                if (wpop)  wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};
                if (rpush) rwp <= rwp + 2'd1;
                if (rpop)  rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                // status flag clears
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wr && adr_i == 2'd2 && spe && wfull) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        sck_o <= spcr[3];
                        if (!wempty) begin
                            sh     <= wmem[wrp];
                            mosi_o <= wmem[wrp][7];
                            cnt    <= hm1;
                            ecnt   <= 4'd0;
                            state  <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            cnt   <= hm1;
                            sck_o <= ~sck_o;
                            ecnt  <= ecnt + 4'd1;
                            if (!ecnt[0]) begin
                                // leading edge
                                if (spcr[2]) mosi_o <= sh[7];
                            end else begin
                                // trailing edge
                                sh <= {sh[6:0], miso_i};
                                if (!spcr[2]) mosi_o <= sh[6];
                                if (ecnt == 4'd15) state <= S_FIN;
                            end
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: begin // S_FIN
                        if (tcnt == sper[7:6]) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

endmodule
