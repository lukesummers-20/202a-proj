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
    state_t st;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [7:0]  tx, rx;
    logic [3:0]  k;
    logic [10:0] cnt;
    logic [1:0]  tcnt;

    logic access, wr, rd, spe, cpol, cpha;
    logic wpush, wpop, rpush, rpop;
    logic [3:0]  rate;
    logic [10:0] halfm1;
    logic tick;
    logic [7:0] spsr;
    logic [7:0] rdval;

    assign access = cyc_i & stb_i & ~ack_o;
    assign wr   = access & we_i;
    assign rd   = access & ~we_i;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'b0000: halfm1 = 11'd0;
            4'b0001: halfm1 = 11'd1;
            4'b0010: halfm1 = 11'd3;
            4'b0011: halfm1 = 11'd15;
            4'b0100: halfm1 = 11'd31;
            4'b0101: halfm1 = 11'd7;
            4'b0110: halfm1 = 11'd63;
            4'b0111: halfm1 = 11'd127;
            4'b1000: halfm1 = 11'd255;
            4'b1001: halfm1 = 11'd511;
            4'b1010: halfm1 = 11'd1023;
            4'b1011: halfm1 = 11'd2047;
            default: halfm1 = 11'd0;
        endcase
    end

    assign tick  = (cnt == halfm1);
    assign wpush = wr && (adr_i == 2'd2) && spe && (wcnt != 3'd4);
    assign wpop  = (st == S_IDLE) && spe && (wcnt != 3'd0);
    assign rpush = (st == S_DONE) && (rcnt != 3'd4);
    assign rpop  = rd && (adr_i == 2'd2) && (rcnt != 3'd0);

    assign spsr = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                   (rcnt == 3'd4), (rcnt == 3'd0)};

    always_comb begin
        case (adr_i)
            2'd0:    rdval = spcr;
            2'd1:    rdval = spsr;
            2'd2:    rdval = rmem[rrp];
            default: rdval = sper;
        endcase
    end

    assign inta_o = spif & spcr[7];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
            spif  <= 1'b0;
            wcol  <= 1'b0;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
            tx <= 8'h00; rx <= 8'h00;
            k <= 4'd0; cnt <= 11'd0; tcnt <= 2'd0;
            st <= S_IDLE;
            sck_o <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o <= access;
            if (access) dat_o <= rdval;

            // bus writes
            if (wr) begin
                case (adr_i)
                    2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    2'd1: begin
                        if (dat_i[7]) spif <= 1'b0;
                        if (dat_i[6]) wcol <= 1'b0;
                    end
                    2'd2: begin
                        if (spe && wcnt == 3'd4) wcol <= 1'b1;
                    end
                    default: sper <= dat_i;
                endcase
            end

            // write FIFO
            if (wpush) begin
                wmem[wwp] <= dat_i;
                wwp <= wwp + 2'd1;
            end
            if (wpop) wrp <= wrp + 2'd1;
            wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

            // read FIFO
            if (rpush) begin
                rmem[rwp] <= rx;
                rwp <= rwp + 2'd1;
            end
            if (rpop) rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

            // engine
            case (st)
                S_IDLE: begin
                    if (spe) begin
                        sck_o <= cpol;
                        if (wcnt != 3'd0) begin
                            cnt <= 11'd0;
                            k   <= 4'd0;
                            st  <= S_RUN;
                            if (!cpha) begin
                                mosi_o <= wmem[wrp][7];
                                tx     <= {wmem[wrp][6:0], 1'b0};
                            end else begin
                                tx     <= wmem[wrp];
                            end
                        end
                    end
                end
                S_RUN: begin
                    if (tick) begin
                        cnt   <= 11'd0;
                        sck_o <= ~sck_o;
                        k     <= k + 4'd1;
                        if (!cpha) begin
                            if (!k[0]) rx <= {rx[6:0], miso_i};
                            else if (k != 4'd15) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                        end else begin
                            if (!k[0]) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end else rx <= {rx[6:0], miso_i};
                        end
                        if (k == 4'd15) st <= S_DONE;
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
                default: begin // S_DONE
                    st <= S_IDLE;
                    if (tcnt == sper[7:6]) begin
                        tcnt <= 2'd0;
                        spif <= 1'b1;
                    end else begin
                        tcnt <= tcnt + 2'd1;
                    end
                end
            endcase

            // disabled state overrides
            if (!spe) begin
                st    <= S_IDLE;
                sck_o <= 1'b0;
                spif  <= 1'b0;
                wcol  <= 1'b0;
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
                tcnt <= 2'd0;
                cnt <= 11'd0;
                k <= 4'd0;
            end
        end
    end

endmodule
