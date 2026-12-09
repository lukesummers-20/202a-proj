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
    logic       spe, spie, cpol, cpha;
    logic [1:0] icnt;

    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwr, wrd, rwr, rrd;
    logic [2:0] wcount, rcount;

    logic [7:0] sh, rx;
    logic       mosi_q, sck_q;
    logic [10:0] cnt, hm1;
    logic [3:0] edge_n;
    logic [1:0] xcnt;

    logic access, wr, rd;
    logic wf_full, wf_empty, rf_full, rf_empty;
    logic wf_push, wf_pop, rf_push, rf_pop, wcol_set, tick;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign icnt = sper[7:6];

    assign access = cyc_i & stb_i & ~ack_o;
    assign wr = access & we_i;
    assign rd = access & ~we_i;

    assign wf_full  = (wcount == 3'd4);
    assign wf_empty = (wcount == 3'd0);
    assign rf_full  = (rcount == 3'd4);
    assign rf_empty = (rcount == 3'd0);

    assign wf_push  = wr & (adr_i == 2'd2) & spe & ~wf_full;
    assign wcol_set = wr & (adr_i == 2'd2) & spe & wf_full;
    assign wf_pop   = (state == S_IDLE) & spe & ~wf_empty;
    assign rf_pop   = rd & (adr_i == 2'd2) & ~rf_empty;
    assign rf_push  = (state == S_FIN) & spe & ~rf_full;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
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
            default: hm1 = 11'd0;
        endcase
    end

    assign tick = (state == S_RUN) && (cnt == hm1);

    assign mosi_o = mosi_q;
    assign sck_o  = spe ? ((state == S_RUN) ? sck_q : cpol) : 1'b0;
    assign inta_o = spif & spie;

    // memories, no reset
    always_ff @(posedge clk_i) begin
        if (wf_push) wmem[wwr] <= dat_i;
        if (rf_push) rmem[rwr] <= rx;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            wwr    <= 2'd0;
            wrd    <= 2'd0;
            rwr    <= 2'd0;
            rrd    <= 2'd0;
            wcount <= 3'd0;
            rcount <= 3'd0;
            sh     <= 8'h00;
            rx     <= 8'h00;
            mosi_q <= 1'b0;
            sck_q  <= 1'b0;
            cnt    <= 11'd0;
            edge_n <= 4'd0;
            xcnt   <= 2'd0;
            state  <= S_IDLE;
        end else begin
            ack_o <= access;

            if (access) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr | 8'h10;
                        2'd1: dat_o <= {spif, wcol, 2'b00, wf_full, wf_empty, rf_full, rf_empty};
                        2'd2: dat_o <= rmem[rrd];
                        2'd3: dat_o <= sper;
                    endcase
                end
            end

            if (!spe) begin
                wwr    <= 2'd0;
                wrd    <= 2'd0;
                rwr    <= 2'd0;
                rrd    <= 2'd0;
                wcount <= 3'd0;
                rcount <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                xcnt   <= 2'd0;
                state  <= S_IDLE;
                cnt    <= 11'd0;
                edge_n <= 4'd0;
            end else begin
                // write FIFO
                if (wf_push) wwr <= wwr + 2'd1;
                if (wf_pop)  wrd <= wrd + 2'd1;
                if (wf_push && !wf_pop)      wcount <= wcount + 3'd1;
                else if (!wf_push && wf_pop) wcount <= wcount - 3'd1;

                // read FIFO
                if (rf_push) rwr <= rwr + 2'd1;
                if (rf_pop)  rrd <= rrd + 2'd1;
                if (rf_push && !rf_pop)      rcount <= rcount + 3'd1;
                else if (!rf_push && rf_pop) rcount <= rcount - 3'd1;

                if (wcol_set) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        if (wf_pop) begin
                            sh     <= wmem[wrd];
                            mosi_q <= wmem[wrd][7];
                            sck_q  <= cpol;
                            cnt    <= 11'd0;
                            edge_n <= 4'd0;
                            state  <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt    <= 11'd0;
                            sck_q  <= ~sck_q;
                            edge_n <= edge_n + 4'd1;
                            if (!edge_n[0]) begin
                                if (!cpha) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    mosi_q <= sh[7];
                                    sh     <= {sh[6:0], 1'b0};
                                end
                            end else begin
                                if (!cpha) begin
                                    mosi_q <= sh[6];
                                    sh     <= {sh[6:0], 1'b0};
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end
                            if (edge_n == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    S_FIN: begin
                        if (xcnt == icnt) begin
                            xcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            xcnt <= xcnt + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
