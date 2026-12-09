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
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [7:0] txs, rxs;
    logic [3:0] idx;
    logic [1:0] tcnt;
    logic [10:0] cnt;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic wfull, wempty, rfull, rempty;
    assign wfull  = wcnt[2];
    assign wempty = (wcnt == 3'd0);
    assign rfull  = rcnt[2];
    assign rempty = (rcnt == 3'd0);

    logic acc, wr, rd;
    assign acc = cyc_i & stb_i & ~ack_o;
    assign wr  = acc & we_i;
    assign rd  = acc & ~we_i;

    logic spdr_wr, w_push, w_pop, r_push, r_pop;
    assign spdr_wr = wr & (adr_i == 2'd2) & spe;
    assign w_push  = spdr_wr & ~wfull;
    assign w_pop   = (state == S_IDLE) & spe & ~wempty;
    assign r_push  = (state == S_DONE) & spe;
    assign r_pop   = rd & (adr_i == 2'd2);

    logic [10:0] half_m1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: half_m1 = 11'd0;
            4'b0001: half_m1 = 11'd1;
            4'b0010: half_m1 = 11'd3;
            4'b0011: half_m1 = 11'd15;
            4'b0100: half_m1 = 11'd31;
            4'b0101: half_m1 = 11'd7;
            4'b0110: half_m1 = 11'd63;
            4'b0111: half_m1 = 11'd127;
            4'b1000: half_m1 = 11'd255;
            4'b1001: half_m1 = 11'd511;
            4'b1010: half_m1 = 11'd1023;
            4'b1011: half_m1 = 11'd2047;
            default: half_m1 = 11'd0;
        endcase
    end

    logic [7:0] rdata;
    always_comb begin
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    assign inta_o = spif & spcr[7];

    // FIFO memories
    always_ff @(posedge clk_i) begin
        if (w_push) wmem[wwp] <= dat_i;
        if (r_push) rmem[rwp] <= rxs;
    end

    logic tick;
    assign tick = (cnt == 11'd0);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            txs   <= 8'h00;
            rxs   <= 8'h00;
            idx   <= 4'd0;
            tcnt  <= 2'd0;
            cnt   <= 11'd0;
            state <= S_IDLE;
            sck_o <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= acc;
            if (rd) dat_o <= rdata;
            if (wr && adr_i == 2'd0) spcr <= dat_i;
            if (wr && adr_i == 2'd3) sper <= dat_i;

            if (!spe) begin
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= 2'd0;
                idx   <= 4'd0;
                state <= S_IDLE;
                sck_o <= 1'b0;
            end else begin
                // FIFO pointers and counts
                if (w_push) wwp <= wwp + 2'd1;
                if (w_pop)  wrp <= wrp + 2'd1;
                if (r_push) rwp <= rwp + 2'd1;
                if (r_pop)  rrp <= rrp + 2'd1;
                if (w_push && !w_pop)      wcnt <= wcnt + 3'd1;
                else if (!w_push && w_pop) wcnt <= wcnt - 3'd1;
                if (r_push && !r_pop)      rcnt <= rcnt + 3'd1;
                else if (!r_push && r_pop) rcnt <= rcnt - 3'd1;

                // flags
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (spdr_wr && wfull) wcol <= 1'b1;

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        idx   <= 4'd0;
                        if (!wempty) begin
                            cnt   <= half_m1;
                            state <= S_RUN;
                            if (cpha) begin
                                txs <= wmem[wrp];
                            end else begin
                                mosi_o <= wmem[wrp][7];
                                txs    <= {wmem[wrp][6:0], 1'b0};
                            end
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= half_m1;
                            sck_o <= ~sck_o;
                            idx   <= idx + 4'd1;
                            if (!idx[0]) begin // leading edge
                                if (!cpha) rxs <= {rxs[6:0], miso_i};
                                else begin
                                    mosi_o <= txs[7];
                                    txs    <= {txs[6:0], 1'b0};
                                end
                            end else begin     // trailing edge
                                if (!cpha) begin
                                    mosi_o <= txs[7];
                                    txs    <= {txs[6:0], 1'b0};
                                end else rxs <= {rxs[6:0], miso_i};
                            end
                            if (idx == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: begin // S_DONE
                        sck_o <= cpol;
                        state <= S_IDLE;
                        if (tcnt == sper[7:6]) begin
                            tcnt <= 2'd0;
                            spif <= 1'b1;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
