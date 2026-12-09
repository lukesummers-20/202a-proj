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

    typedef enum logic [1:0] {IDLE, RUN, DONE} state_t;
    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [4];
    logic [1:0] wwp, wrp;
    logic [2:0] wcnt;
    logic [7:0] rmem [4];
    logic [1:0] rwp, rrp;
    logic [2:0] rcnt;

    logic [7:0]  shreg, rxsh;
    logic [2:0]  bitcnt;
    logic [1:0]  tcnt;
    logic        phase;
    logic [11:0] cnt;
    logic        sck_int;

    logic spe, cpol, cpha, spie;
    logic wfull, wempty, rfull, rempty;
    logic access, wpush, wpop, rpush, rpop;
    logic [3:0]  rate;
    logic [11:0] halfm1;
    logic [7:0]  spsr;
    logic [7:0]  wd;

    assign spe   = spcr[6];
    assign cpol  = spcr[3];
    assign cpha  = spcr[2];
    assign spie  = spcr[7];

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign access = cyc_i & stb_i & ~ack_o;

    assign wpush = access & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign wpop  = (state == IDLE) & spe & ~wempty;
    assign rpush = (state == DONE) & spe & ~rfull;
    assign rpop  = access & ~we_i & (adr_i == 2'd2) & spe & ~rempty;

    assign rate = {sper[1:0], spcr[1:0]};

    always_comb begin
        case (rate)
            4'd0:    halfm1 = 12'd0;
            4'd1:    halfm1 = 12'd1;
            4'd2:    halfm1 = 12'd3;
            4'd3:    halfm1 = 12'd15;
            4'd4:    halfm1 = 12'd31;
            4'd5:    halfm1 = 12'd7;
            4'd6:    halfm1 = 12'd63;
            4'd7:    halfm1 = 12'd127;
            4'd8:    halfm1 = 12'd255;
            4'd9:    halfm1 = 12'd511;
            4'd10:   halfm1 = 12'd1023;
            default: halfm1 = 12'd2047;
        endcase
    end

    assign spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    assign inta_o = spif & spie;
    assign sck_o  = spe ? sck_int : 1'b0;
    assign wd     = wmem[wrp];

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            wwp     <= 2'd0;
            wrp     <= 2'd0;
            wcnt    <= 3'd0;
            rwp     <= 2'd0;
            rrp     <= 2'd0;
            rcnt    <= 3'd0;
            shreg   <= 8'h00;
            rxsh    <= 8'h00;
            bitcnt  <= 3'd0;
            tcnt    <= 2'd0;
            phase   <= 1'b0;
            cnt     <= 12'd0;
            sck_int <= 1'b0;
            state   <= IDLE;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            mosi_o  <= 1'b0;
        end else begin
            ack_o <= cyc_i & stb_i & ~ack_o;

            // bus register access
            if (access) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i | 8'h10;
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr;
                        2'd1: dat_o <= spsr;
                        2'd2: dat_o <= rmem[rrp];
                        2'd3: dat_o <= sper;
                    endcase
                end
            end

            if (!spe) begin
                // core disabled
                wwp     <= 2'd0;
                wrp     <= 2'd0;
                wcnt    <= 3'd0;
                rwp     <= 2'd0;
                rrp     <= 2'd0;
                rcnt    <= 3'd0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                tcnt    <= 2'd0;
                state   <= IDLE;
                sck_int <= cpol;
                cnt     <= 12'd0;
                phase   <= 1'b0;
                bitcnt  <= 3'd0;
            end else begin
                // SPSR flag clears
                if (access && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // write collision
                if (access && we_i && adr_i == 2'd2 && wfull)
                    wcol <= 1'b1;

                // FIFO management
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp <= wwp + 2'd1;
                end
                if (wpop) wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                if (rpush) begin
                    rmem[rwp] <= rxsh;
                    rwp <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                // transfer engine
                case (state)
                    IDLE: begin
                        sck_int <= cpol;
                        cnt     <= 12'd0;
                        phase   <= 1'b0;
                        bitcnt  <= 3'd0;
                        if (!wempty) begin
                            if (!cpha) begin
                                mosi_o <= wd[7];
                                shreg  <= {wd[6:0], 1'b0};
                            end else begin
                                shreg  <= wd;
                            end
                            state <= RUN;
                        end
                    end
                    RUN: begin
                        if (cnt == halfm1) begin
                            cnt <= 12'd0;
                            if (!phase) begin
                                // leading edge
                                sck_int <= ~cpol;
                                phase   <= 1'b1;
                                if (!cpha) begin
                                    rxsh <= {rxsh[6:0], miso_i};
                                end else begin
                                    mosi_o <= shreg[7];
                                    shreg  <= {shreg[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge
                                sck_int <= cpol;
                                phase   <= 1'b0;
                                if (cpha) begin
                                    rxsh <= {rxsh[6:0], miso_i};
                                end else if (bitcnt != 3'd7) begin
                                    mosi_o <= shreg[7];
                                    shreg  <= {shreg[6:0], 1'b0};
                                end
                                bitcnt <= bitcnt + 3'd1;
                                if (bitcnt == 3'd7) state <= DONE;
                            end
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end
                    DONE: begin
                        if (tcnt == sper[7:6]) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                        state <= IDLE;
                    end
                    default: state <= IDLE;
                endcase
            end
        end
    end

endmodule
