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
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [10:0] cnt, hm1;
    logic [3:0]  k;
    logic [7:0]  tx, rx;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic acc;
    assign acc = cyc_i & stb_i & ~ack_o;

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

    logic wpush, wpop, rpush, rpop;
    logic tick, fin_end;
    logic [7:0] rx_final;
    logic [7:0] wd;
    logic [7:0] rdata;
    logic [7:0] status;

    assign tick    = (state == S_RUN) && (cnt == hm1);
    assign fin_end = (state == S_FIN) && (cnt == hm1);
    assign wd      = wmem[wrp];
    assign status  = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                      (rcnt == 3'd4), (rcnt == 3'd0)};

    always_comb begin
        wpush = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
        wpop  = spe & (state == S_IDLE) & (wcnt != 3'd0);
        rpush = spe & fin_end;
        rpop  = acc & ~we_i & (adr_i == 2'd2);
        rx_final = cpha ? {rx[6:0], miso_i} : rx;
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = status;
            2'd2:    rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    always_comb begin
        inta_o = spif & spcr[7];
    end

    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (rpush) rmem[rwp] <= rx_final;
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
            cnt    <= 11'd0;
            k      <= 4'd0;
            tx     <= 8'd0;
            rx     <= 8'd0;
            tcnt   <= 2'd0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= acc;

            // bus
            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        default: begin
                            if (spe && wcnt == 3'd4) wcol <= 1'b1;
                        end
                    endcase
                end
            end

            // FIFO bookkeeping
            if (wpush) wwp <= wwp + 2'd1;
            if (wpop)  wrp <= wrp + 2'd1;
            if (rpush) rwp <= rwp + 2'd1;
            if (rpop)  rrp <= rrp + 2'd1;
            wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};
            rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

            // SPI engine
            case (state)
                S_IDLE: begin
                    sck_o <= cpol;
                    cnt   <= 11'd0;
                    k     <= 4'd0;
                    if (wcnt != 3'd0) begin
                        if (cpha) begin
                            tx <= wd;
                        end else begin
                            mosi_o <= wd[7];
                            tx     <= {wd[6:0], 1'b0};
                        end
                        state <= S_RUN;
                    end
                end
                S_RUN: begin
                    if (cnt == hm1) begin
                        cnt   <= 11'd0;
                        sck_o <= ~sck_o;
                        k     <= k + 4'd1;
                        if (k[0]) begin
                            if (!cpha) begin
                                rx     <= {rx[6:0], miso_i};
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                        end else begin
                            if (cpha) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                                if (k != 4'd0) rx <= {rx[6:0], miso_i};
                            end
                        end
                        if (k == 4'd15) state <= S_FIN;
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
                default: begin // S_FIN
                    if (cnt == hm1) begin
                        cnt   <= 11'd0;
                        state <= S_IDLE;
                        if (tcnt == sper[7:6]) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
            endcase

            // disabled core overrides
            if (!spe) begin
                state <= S_IDLE;
                sck_o <= 1'b0;
                cnt   <= 11'd0;
                k     <= 4'd0;
                wwp   <= 2'd0;
                wrp   <= 2'd0;
                rwp   <= 2'd0;
                rrp   <= 2'd0;
                wcnt  <= 3'd0;
                rcnt  <= 3'd0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                tcnt  <= 2'd0;
            end
        end
    end

endmodule
