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
    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [10:0] cnt;
    logic [3:0] e;
    logic [7:0] tx, rx;
    logic spif, wcol;
    logic [1:0] tcnt;

    logic spe, cpol, cpha;
    logic [10:0] hm1;
    logic acc, wpush, wpop, rpush, rpop;
    logic [7:0] rdata;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign acc  = cyc_i & stb_i & ~ack_o;

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:  hm1 = 11'd0;
            4'd1:  hm1 = 11'd1;
            4'd2:  hm1 = 11'd3;
            4'd3:  hm1 = 11'd15;
            4'd4:  hm1 = 11'd31;
            4'd5:  hm1 = 11'd7;
            4'd6:  hm1 = 11'd63;
            4'd7:  hm1 = 11'd127;
            4'd8:  hm1 = 11'd255;
            4'd9:  hm1 = 11'd511;
            4'd10: hm1 = 11'd1023;
            4'd11: hm1 = 11'd2047;
            default: hm1 = 11'd0;
        endcase
    end

    always_comb begin
        wpush = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
        wpop  = spe & (state == S_IDLE) & (wcnt != 3'd0);
        rpush = spe & (state == S_FIN) & (cnt == hm1);
        rpop  = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
        case (adr_i)
            2'd0: rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1: rdata = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                           (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2: rdata = rmem[rrp];
            default: rdata = sper;
        endcase
        inta_o = spif & spcr[7];
    end

    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    logic sck_r, mosi_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
            cnt <= 11'd0; e <= 4'd0;
            tx <= 8'h00; rx <= 8'h00;
            spif <= 1'b0; wcol <= 1'b0; tcnt <= 2'd0;
            state <= S_IDLE;
            sck_r <= 1'b0;
            mosi_r <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;

            if (acc) begin
                dat_o <= rdata;
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= dat_i;
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
                spif <= 1'b0; wcol <= 1'b0; tcnt <= 2'd0;
                state <= S_IDLE;
                sck_r <= 1'b0;
                cnt <= 11'd0; e <= 4'd0;
            end else begin
                // status register writes
                if (acc & we_i & (adr_i == 2'd1)) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (acc & we_i & (adr_i == 2'd2) & (wcnt == 3'd4)) wcol <= 1'b1;

                // write FIFO
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wpop) wrp <= wrp + 2'd1;
                if (wpush & ~wpop) wcnt <= wcnt + 3'd1;
                else if (~wpush & wpop) wcnt <= wcnt - 3'd1;

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx;
                    rwp <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                if (rpush & ~rpop) rcnt <= rcnt + 3'd1;
                else if (~rpush & rpop) rcnt <= rcnt - 3'd1;

                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        cnt <= 11'd0;
                        e <= 4'd0;
                        if (wcnt != 3'd0) begin
                            if (cpha) begin
                                tx <= wmem[wrp];
                            end else begin
                                mosi_r <= wmem[wrp][7];
                                tx <= {wmem[wrp][6:0], 1'b0};
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == hm1) begin
                            cnt <= 11'd0;
                            e <= e + 4'd1;
                            sck_r <= ~sck_r;
                            if (!cpha) begin
                                if (!e[0]) rx <= {rx[6:0], miso_i};
                                else begin
                                    mosi_r <= tx[7];
                                    tx <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                if (!e[0]) begin
                                    mosi_r <= tx[7];
                                    tx <= {tx[6:0], 1'b0};
                                end else rx <= {rx[6:0], miso_i};
                            end
                            if (e == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    default: begin // S_FIN
                        if (cnt == hm1) begin
                            cnt <= 11'd0;
                            state <= S_IDLE;
                            if (tcnt == sper[7:6]) begin
                                tcnt <= 2'd0;
                                spif <= 1'b1;
                            end else begin
                                tcnt <= tcnt + 2'd1;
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
