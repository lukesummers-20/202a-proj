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

    typedef enum logic {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic       spe, cpol, cpha, spie;
    logic [1:0] icnt;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign spie = spcr[7];
    assign icnt = sper[7:6];

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic       wfull, wempty, rfull, rempty;

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    // bus
    logic access, wr, rd;
    assign access = cyc_i & stb_i & ~ack_o;
    assign wr = access & we_i;
    assign rd = access & ~we_i;

    // engine
    logic [10:0] cnt, limit;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx, rx_n;
    logic [1:0]  tcnt;
    logic        tick, sample, done;
    logic        w_push, w_pop, r_push, r_pop;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: limit = 11'd0;
            4'b0001: limit = 11'd1;
            4'b0010: limit = 11'd3;
            4'b0011: limit = 11'd15;
            4'b0100: limit = 11'd31;
            4'b0101: limit = 11'd7;
            4'b0110: limit = 11'd63;
            4'b0111: limit = 11'd127;
            4'b1000: limit = 11'd255;
            4'b1001: limit = 11'd511;
            4'b1010: limit = 11'd1023;
            4'b1011: limit = 11'd2047;
            default: limit = 11'd0;
        endcase
    end

    assign tick   = (state == S_RUN) && (cnt == limit);
    assign sample = tick && (cpha ? ecnt[0] : ~ecnt[0]);
    assign rx_n   = sample ? {rx[6:0], miso_i} : rx;
    assign done   = tick && (ecnt == 4'd15);

    assign w_push = wr && (adr_i == 2'd2) && spe && !wfull;
    assign w_pop  = (state == S_IDLE) && spe && !wempty;
    assign r_push = done && spe && !rfull;
    assign r_pop  = rd && (adr_i == 2'd2) && !rempty;

    logic [7:0] spsr, rdata;
    always_comb begin
        spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
        case (adr_i)
            2'd0:    rdata = spcr;
            2'd1:    rdata = spsr;
            2'd2:    rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    assign inta_o = spif & spie;

    // memories (no reset)
    always_ff @(posedge clk_i) begin
        if (w_push) wmem[wwp] <= dat_i;
        if (r_push) rmem[rwp] <= rx_n;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            wwp    <= 2'd0;
            wrp    <= 2'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
            wcnt   <= 3'd0;
            rcnt   <= 3'd0;
            state  <= S_IDLE;
            cnt    <= 11'd0;
            ecnt   <= 4'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            tcnt   <= 2'd0;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;

            if (access) begin
                dat_o <= rdata;
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                state <= S_IDLE;
                cnt   <= 11'd0;
                ecnt  <= 4'd0;
                tcnt  <= 2'd0;
                sck_o <= 1'b0;
            end else begin
                // SPSR flag clears
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // write FIFO
                if (wr && adr_i == 2'd2 && wfull) wcol <= 1'b1;
                if (w_push) wwp <= wwp + 2'd1;
                if (w_pop)  wrp <= wrp + 2'd1;
                if (w_push && !w_pop)      wcnt <= wcnt + 3'd1;
                else if (!w_push && w_pop) wcnt <= wcnt - 3'd1;
                // read FIFO
                if (r_push) rwp <= rwp + 2'd1;
                if (r_pop)  rrp <= rrp + 2'd1;
                if (r_push && !r_pop)      rcnt <= rcnt + 3'd1;
                else if (!r_push && r_pop) rcnt <= rcnt - 3'd1;

                // engine
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (!wempty) begin
                            tx   <= wmem[wrp];
                            if (!cpha) mosi_o <= wmem[wrp][7];
                            cnt  <= 11'd0;
                            ecnt <= 4'd0;
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (tick) begin
                            cnt   <= 11'd0;
                            sck_o <= ~sck_o;
                            rx    <= rx_n;
                            ecnt  <= ecnt + 4'd1;
                            if (!cpha) begin
                                if (ecnt[0]) begin
                                    tx     <= {tx[6:0], 1'b0};
                                    mosi_o <= tx[6];
                                end
                            end else begin
                                if (!ecnt[0]) begin
                                    tx     <= {tx[6:0], 1'b0};
                                    mosi_o <= tx[7];
                                end
                            end
                            if (ecnt == 4'd15) begin
                                state <= S_IDLE;
                                if (tcnt == icnt) begin
                                    tcnt <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    tcnt <= tcnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
