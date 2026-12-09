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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIN1, S_FIN2} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwr, wrd, rwr, rrd;
    logic [2:0] wcnt, rcnt;

    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  sh, rx;
    logic        samp_d;
    logic [1:0]  tcnt;
    logic        sck_r, mosi_r;

    logic spe, cpol, cpha, spie;
    logic [1:0] icnt;
    logic [3:0] rate;
    logic [10:0] hm1;
    logic access, wr_spdr, rd_spdr, wpush, wcol_set, rpop, wpop, rpush, tick;
    logic wfull, wempty, rfull, rempty;
    logic [7:0] rdata;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];
    assign rate = {sper[1:0], spcr[1:0]};

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    always_comb begin
        case (rate)
            4'b0000: hm1 = 11'd0;
            4'b0001: hm1 = 11'd1;
            4'b0010: hm1 = 11'd3;
            4'b0011: hm1 = 11'd15;
            4'b0100: hm1 = 11'd31;
            4'b0101: hm1 = 11'd7;
            4'b0110: hm1 = 11'd63;
            4'b0111: hm1 = 11'd127;
            4'b1000: hm1 = 11'd255;
            4'b1001: hm1 = 11'd511;
            4'b1010: hm1 = 11'd1023;
            4'b1011: hm1 = 11'd2047;
            default: hm1 = 11'd2047;
        endcase
    end

    always_comb begin
        access   = cyc_i & stb_i & ~ack_o;
        wr_spdr  = access & we_i & (adr_i == 2'd2);
        rd_spdr  = access & ~we_i & (adr_i == 2'd2);
        wpush    = wr_spdr & spe & ~wfull;
        wcol_set = wr_spdr & spe & wfull;
        rpop     = rd_spdr & ~rempty;
        wpop     = (state == S_IDLE) & spe & ~wempty;
        rpush    = (state == S_FIN2);
        tick     = (state == S_RUN) & (cnt == hm1);
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdata = rmem[rrd];
            default: rdata = sper;
        endcase
    end

    assign inta_o = spif & spie;
    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wwr    <= 2'd0;
            wrd    <= 2'd0;
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            wcnt   <= 3'd0;
            rcnt   <= 3'd0;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            sh     <= 8'h00;
            rx     <= 8'h00;
            samp_d <= 1'b0;
            tcnt   <= 2'd0;
            sck_r  <= 1'b0;
            mosi_r <= 1'b0;
            state  <= S_IDLE;
        end else begin
            ack_o <= access;
            if (access)
                dat_o <= rdata;

            if (access & we_i) begin
                case (adr_i)
                    2'd0: spcr <= dat_i;
                    2'd3: sper <= dat_i;
                    default: ;
                endcase
            end

            if (!spe) begin
                spif   <= 1'b0;
                wcol   <= 1'b0;
                wwr    <= 2'd0;
                wrd    <= 2'd0;
                rwr    <= 2'd0;
                rrd    <= 2'd0;
                wcnt   <= 3'd0;
                rcnt   <= 3'd0;
                cnt    <= 11'd0;
                ecnt   <= 4'd0;
                samp_d <= 1'b0;
                tcnt   <= 2'd0;
                sck_r  <= 1'b0;
                state  <= S_IDLE;
            end else begin
                // SPSR flag clears
                if (access & we_i & (adr_i == 2'd1)) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set) wcol <= 1'b1;

                // write FIFO
                if (wpush) begin
                    wmem[wwr] <= dat_i;
                    wwr <= wwr + 2'd1;
                end
                if (wpop) wrd <= wrd + 2'd1;
                case ({wpush, wpop})
                    2'b10:   wcnt <= wcnt + 3'd1;
                    2'b01:   wcnt <= wcnt - 3'd1;
                    default: ;
                endcase

                // read FIFO
                if (rpush) begin
                    rmem[rwr] <= rx;
                    rwr <= rwr + 2'd1;
                end
                if (rpop) rrd <= rrd + 2'd1;
                case ({rpush, rpop})
                    2'b10:   rcnt <= rcnt + 3'd1;
                    2'b01:   rcnt <= rcnt - 3'd1;
                    default: ;
                endcase

                // transfer engine
                samp_d <= 1'b0;
                if (samp_d) rx <= {rx[6:0], miso_i};

                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (wpop) begin
                            sh <= wmem[wrd];
                            if (!cpha) mosi_r <= wmem[wrd][7];
                            cnt   <= 11'd0;
                            ecnt  <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        samp_d <= tick & ecnt[0] & cpha;
                        if (tick) begin
                            cnt   <= 11'd0;
                            sck_r <= ~sck_r;
                            ecnt  <= ecnt + 4'd1;
                            if (!cpha) begin
                                if (ecnt[0]) begin
                                    rx <= {rx[6:0], miso_i};
                                    if (ecnt != 4'd15) begin
                                        mosi_r <= sh[6];
                                        sh     <= {sh[6:0], 1'b0};
                                    end
                                end
                            end else begin
                                if (!ecnt[0]) begin
                                    mosi_r <= sh[7];
                                    sh     <= {sh[6:0], 1'b0};
                                end
                            end
                            if (ecnt == 4'd15) state <= S_FIN1;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    S_FIN1: begin
                        state <= S_FIN2;
                    end
                    S_FIN2: begin
                        if (tcnt == icnt) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
