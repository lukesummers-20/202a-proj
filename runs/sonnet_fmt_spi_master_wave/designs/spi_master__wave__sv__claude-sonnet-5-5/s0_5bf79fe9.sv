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

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwr, wrd, rwr, rrd;
    logic [2:0] wcnt, rcnt;

    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  txs, rxs;
    logic [1:0]  tcnt;

    logic acc, spe, cpol, cpha;
    logic wempty, wfull, rempty, rfull;
    logic tick;
    logic w_push, w_col, r_pop, w_pop, r_push, done_evt;
    logic [10:0] hm1;
    logic [7:0] txbyte;

    assign acc    = cyc_i & stb_i & ~ack_o;
    assign spe    = spcr[6];
    assign cpol   = spcr[3];
    assign cpha   = spcr[2];
    assign wempty = (wcnt == 3'd0);
    assign wfull  = (wcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign tick   = (cnt == 11'd0);

    assign w_push = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign w_col  = acc & we_i & (adr_i == 2'd2) & spe & wfull;
    assign r_pop  = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
    assign w_pop  = spe & (state == S_IDLE) & ~wempty;
    assign done_evt = (state == S_DONE) & tick;
    assign r_push = done_evt & spe & ~rfull;

    assign txbyte = wmem[wrd];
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
            default: hm1 = 11'd2047;
        endcase
    end

    always_ff @(posedge clk_i) begin
        if (w_push) wmem[wwr] <= dat_i;
        if (r_push) rmem[rwr] <= rxs;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            wwr   <= 2'd0;
            wrd   <= 2'd0;
            rwr   <= 2'd0;
            rrd   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            cnt   <= 11'd0;
            ecnt  <= 4'd0;
            txs   <= 8'd0;
            rxs   <= 8'd0;
            tcnt  <= 2'd0;
            state <= S_IDLE;
            ack_o <= 1'b0;
            dat_o <= 8'd0;
            sck_o <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= acc;

            // bus reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr | 8'h10;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_o <= rmem[rrd];
                    default: dat_o <= sper;
                endcase
            end

            // bus register writes
            if (acc && we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                state  <= S_IDLE;
                wwr    <= 2'd0;
                wrd    <= 2'd0;
                rwr    <= 2'd0;
                rrd    <= 2'd0;
                wcnt   <= 3'd0;
                rcnt   <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcnt   <= 2'd0;
                sck_o  <= 1'b0;
                cnt    <= 11'd0;
                ecnt   <= 4'd0;
            end else begin
                // flag clears via SPSR
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (w_col) wcol <= 1'b1;

                // FIFO pointers / counts
                if (w_push) wwr <= wwr + 2'd1;
                if (w_pop)  wrd <= wrd + 2'd1;
                if (r_push) rwr <= rwr + 2'd1;
                if (r_pop)  rrd <= rrd + 2'd1;
                case ({w_push, w_pop})
                    2'b10:   wcnt <= wcnt + 3'd1;
                    2'b01:   wcnt <= wcnt - 3'd1;
                    default: ;
                endcase
                case ({r_push, r_pop})
                    2'b10:   rcnt <= rcnt + 3'd1;
                    2'b01:   rcnt <= rcnt - 3'd1;
                    default: ;
                endcase

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (w_pop) begin
                            state <= S_RUN;
                            cnt   <= hm1;
                            ecnt  <= 4'd0;
                            if (cpha) begin
                                txs <= txbyte;
                            end else begin
                                mosi_o <= txbyte[7];
                                txs    <= {txbyte[6:0], 1'b0};
                            end
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= hm1;
                            sck_o <= ~sck_o;
                            ecnt  <= ecnt + 4'd1;
                            if (ecnt[0] == cpha)
                                rxs <= {rxs[6:0], miso_i};
                            if (ecnt[0] != cpha) begin
                                mosi_o <= txs[7];
                                txs    <= {txs[6:0], 1'b0};
                            end
                            if (ecnt == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: begin // S_DONE
                        if (tick) begin
                            state <= S_IDLE;
                            if (tcnt == sper[7:6]) begin
                                tcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                tcnt <= tcnt + 2'd1;
                            end
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
