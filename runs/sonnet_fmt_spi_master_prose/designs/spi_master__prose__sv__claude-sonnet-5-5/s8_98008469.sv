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

    typedef enum logic {IDLE = 1'b0, RUN = 1'b1} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [7:0] tx, rx;
    logic [11:0] cnt, hm1;
    logic [3:0] e;
    logic       sck_r;
    logic [1:0] tcnt;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic accept;
    assign accept = cyc_i & stb_i & ~ack_o;

    logic wfull, wempty, rfull, rempty;
    assign wfull  = wcnt[2];
    assign wempty = (wcnt == 3'd0);
    assign rfull  = rcnt[2];
    assign rempty = (rcnt == 3'd0);

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hm1 = 12'd0;
            4'b0001: hm1 = 12'd1;
            4'b0010: hm1 = 12'd3;
            4'b0011: hm1 = 12'd15;
            4'b0100: hm1 = 12'd31;
            4'b0101: hm1 = 12'd7;
            4'b0110: hm1 = 12'd63;
            4'b0111: hm1 = 12'd127;
            4'b1000: hm1 = 12'd255;
            4'b1001: hm1 = 12'd511;
            4'b1010: hm1 = 12'd1023;
            default: hm1 = 12'd2047;
        endcase
    end

    logic tick, wpush, wpop, rpush, rpop, wcol_set;
    logic [7:0] rpush_data;
    assign tick       = (cnt == hm1);
    assign wpush      = accept & we_i & (adr_i == 2'd2) & spe & ~wfull;
    assign wcol_set   = accept & we_i & (adr_i == 2'd2) & spe & wfull;
    assign wpop       = spe & (state == IDLE) & ~wempty;
    assign rpush      = spe & (state == RUN) & tick & (e == 4'd15);
    assign rpop       = accept & ~we_i & (adr_i == 2'd2) & spe & ~rempty;
    assign rpush_data = {rx[6:0], miso_i};

    assign sck_o = spe ? ((state == RUN) ? sck_r : cpol) : 1'b0;

    // FIFO memories
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (rpush) rmem[rwp] <= rpush_data;
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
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
            tx     <= 8'h00;
            rx     <= 8'h00;
            cnt    <= 12'd0;
            e      <= 4'd0;
            sck_r  <= 1'b0;
            tcnt   <= 2'd0;
            mosi_o <= 1'b0;
            state  <= IDLE;
        end else begin
            ack_o  <= accept;
            inta_o <= spif & spcr[7];

            // bus access
            if (accept) begin
                case (adr_i)
                    2'd0: begin
                        dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        if (we_i) spcr <= dat_i;
                    end
                    2'd1: begin
                        dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                        if (we_i) begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                    end
                    2'd2: begin
                        dat_o <= rmem[rrp];
                    end
                    default: begin
                        dat_o <= sper;
                        if (we_i) sper <= dat_i;
                    end
                endcase
            end

            // core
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
                cnt   <= 12'd0;
                e     <= 4'd0;
                state <= IDLE;
            end else begin
                if (wcol_set) wcol <= 1'b1;

                if (wpush) wwp <= wwp + 2'd1;
                if (wpop)  wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                if (rpush) rwp <= rwp + 2'd1;
                if (rpop)  rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                case (state)
                    IDLE: begin
                        if (!wempty) begin
                            if (!cpha) begin
                                mosi_o <= wmem[wrp][7];
                                tx     <= {wmem[wrp][6:0], 1'b0};
                            end else begin
                                tx     <= wmem[wrp];
                            end
                            cnt   <= 12'd0;
                            e     <= 4'd0;
                            sck_r <= cpol;
                            state <= RUN;
                        end
                    end
                    RUN: begin
                        if (tick) begin
                            cnt   <= 12'd0;
                            e     <= e + 4'd1;
                            sck_r <= ~sck_r;
                            if (!e[0]) begin
                                if (cpha) begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end else begin
                                rx <= {rx[6:0], miso_i};
                                if (e == 4'd15) begin
                                    state <= IDLE;
                                    if (tcnt == sper[7:6]) begin
                                        spif <= 1'b1;
                                        tcnt <= 2'd0;
                                    end else begin
                                        tcnt <= tcnt + 2'd1;
                                    end
                                end else if (!cpha) begin
                                    mosi_o <= tx[7];
                                    tx     <= {tx[6:0], 1'b0};
                                end
                            end
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end
                endcase
            end
        end
    end

endmodule
