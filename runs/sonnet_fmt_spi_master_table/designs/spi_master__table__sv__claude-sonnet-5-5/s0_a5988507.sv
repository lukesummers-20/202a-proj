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

    typedef enum logic [1:0] {S_IDLE, S_XFER, S_TAIL} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [10:0] cnt;
    logic [3:0]  ecnt;
    logic [7:0]  tx, rx;
    logic        mosi_r, sck_r;
    logic        spif, wcol;
    logic [1:0]  xcnt;

    logic spe, cpol, cpha;
    logic [10:0] halfm1;
    logic tick, acc;
    logic wfull, wempty, rfull, rempty;
    logic w_push, w_pop, r_push, r_pop;
    logic wcol_set, wcol_clr, spif_clr, spif_set;
    logic leading;
    logic [7:0] spsr;

    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign acc = cyc_i & stb_i & ~ack_o;
    assign spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:  halfm1 = 11'd0;
            4'd1:  halfm1 = 11'd1;
            4'd2:  halfm1 = 11'd3;
            4'd3:  halfm1 = 11'd15;
            4'd4:  halfm1 = 11'd31;
            4'd5:  halfm1 = 11'd7;
            4'd6:  halfm1 = 11'd63;
            4'd7:  halfm1 = 11'd127;
            4'd8:  halfm1 = 11'd255;
            4'd9:  halfm1 = 11'd511;
            4'd10: halfm1 = 11'd1023;
            4'd11: halfm1 = 11'd2047;
            default: halfm1 = 11'd0;
        endcase
    end

    assign tick    = (cnt == halfm1);
    assign leading = ~ecnt[0];

    always_comb begin
        w_push   = acc & we_i & (adr_i == 2'd2) & spe & ~wfull;
        wcol_set = acc & we_i & (adr_i == 2'd2) & spe & wfull;
        r_pop    = acc & ~we_i & (adr_i == 2'd2) & ~rempty;
        spif_clr = acc & we_i & (adr_i == 2'd1) & dat_i[7];
        wcol_clr = acc & we_i & (adr_i == 2'd1) & dat_i[6];
        w_pop    = 1'b0;
        r_push   = 1'b0;
        spif_set = 1'b0;
        case (state)
            S_IDLE: begin
                if (!wempty) w_pop = 1'b1;
            end
            S_TAIL: begin
                if (tick) begin
                    r_push = 1'b1;
                    if (xcnt == sper[7:6]) spif_set = 1'b1;
                    if (!wempty) w_pop = 1'b1;
                end
            end
            default: ;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            inta_o <= 1'b0;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
            cnt <= 11'd0; ecnt <= 4'd0;
            tx <= 8'h00; rx <= 8'h00;
            mosi_r <= 1'b0; sck_r <= 1'b0;
            spif <= 1'b0; wcol <= 1'b0; xcnt <= 2'd0;
            state <= S_IDLE;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            // bus access
            if (acc) begin
                if (!we_i) begin
                    case (adr_i)
                        2'd0: dat_o <= spcr;
                        2'd1: dat_o <= spsr;
                        2'd2: dat_o <= rmem[rrp];
                        2'd3: dat_o <= sper;
                    endcase
                end else begin
                    if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
                cnt <= 11'd0; ecnt <= 4'd0;
                state <= S_IDLE;
                sck_r <= 1'b0;
                spif <= 1'b0; wcol <= 1'b0; xcnt <= 2'd0;
            end else begin
                // write FIFO
                if (w_push) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (w_pop) wrp <= wrp + 2'd1;
                case ({w_push, w_pop})
                    2'b10: wcnt <= wcnt + 3'd1;
                    2'b01: wcnt <= wcnt - 3'd1;
                    default: ;
                endcase

                // read FIFO
                if (r_push) begin
                    rmem[rwp] <= rx;
                    rwp <= rwp + 2'd1;
                end
                if (r_pop) rrp <= rrp + 2'd1;
                case ({r_push, r_pop})
                    2'b10: rcnt <= rcnt + 3'd1;
                    2'b01: rcnt <= rcnt - 3'd1;
                    default: ;
                endcase

                // flags
                if (spif_set) spif <= 1'b1;
                else if (spif_clr) spif <= 1'b0;
                if (wcol_set) wcol <= 1'b1;
                else if (wcol_clr) wcol <= 1'b0;

                // engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (w_pop) begin
                            state <= S_XFER;
                            cnt   <= 11'd0;
                            ecnt  <= 4'd0;
                            if (cpha) begin
                                tx <= wmem[wrp];
                            end else begin
                                mosi_r <= wmem[wrp][7];
                                tx     <= {wmem[wrp][6:0], 1'b0};
                            end
                        end
                    end
                    S_XFER: begin
                        if (tick) begin
                            cnt   <= 11'd0;
                            ecnt  <= ecnt + 4'd1;
                            sck_r <= leading ? ~cpol : cpol;
                            if (leading) begin
                                if (cpha) begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end else begin
                                    rx <= {rx[6:0], miso_i};
                                end
                            end else begin
                                if (cpha) begin
                                    rx <= {rx[6:0], miso_i};
                                end else begin
                                    mosi_r <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end
                            if (ecnt == 4'd15) state <= S_TAIL;
                        end else begin
                            cnt <= cnt + 11'd1;
                        end
                    end
                    S_TAIL: begin
                        sck_r <= cpol;
                        if (tick) begin
                            cnt <= 11'd0;
                            if (xcnt == sper[7:6]) xcnt <= 2'd0;
                            else xcnt <= xcnt + 2'd1;
                            if (w_pop) begin
                                state <= S_XFER;
                                ecnt  <= 4'd0;
                                if (cpha) begin
                                    tx <= wmem[wrp];
                                end else begin
                                    mosi_r <= wmem[wrp][7];
                                    tx     <= {wmem[wrp][6:0], 1'b0};
                                end
                            end else begin
                                state <= S_IDLE;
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

    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

endmodule
