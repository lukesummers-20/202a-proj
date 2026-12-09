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

    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [11:0] cnt, hm1;
    logic [3:0]  edge_cnt;
    logic [7:0]  tx, rx;
    logic        sck_r, mosi_r;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha;
    logic [3:0] rate;
    logic [1:0] icnt;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign rate = {sper[1:0], spcr[1:0]};
    assign icnt = sper[7:6];

    always_comb begin
        case (rate)
            4'd0:    hm1 = 12'd0;
            4'd1:    hm1 = 12'd1;
            4'd2:    hm1 = 12'd3;
            4'd3:    hm1 = 12'd15;
            4'd4:    hm1 = 12'd31;
            4'd5:    hm1 = 12'd7;
            4'd6:    hm1 = 12'd63;
            4'd7:    hm1 = 12'd127;
            4'd8:    hm1 = 12'd255;
            4'd9:    hm1 = 12'd511;
            4'd10:   hm1 = 12'd1023;
            default: hm1 = 12'd2047;
        endcase
    end

    logic bus_go, wpush, wfull_wr, wpop, rpush, rpop;
    assign bus_go   = cyc_i & stb_i & ~ack_o;
    assign wpush    = bus_go & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
    assign wfull_wr = bus_go & we_i & (adr_i == 2'd2) & spe & (wcnt == 3'd4);
    assign wpop     = (state == S_IDLE) & spe & (wcnt != 3'd0);
    assign rpush    = (state == S_FIN);
    assign rpop     = bus_go & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);

    logic [7:0] status;
    assign status = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                     (rcnt == 3'd4), (rcnt == 3'd0)};

    assign inta_o = spif & spcr[7];
    assign sck_o  = sck_r;
    assign mosi_o = mosi_r;

    logic edge_now;
    assign edge_now = (state == S_RUN) && (cnt == hm1);

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr     <= 8'h10;
            sper     <= 8'h00;
            ack_o    <= 1'b0;
            dat_o    <= 8'h00;
            spif     <= 1'b0;
            wcol     <= 1'b0;
            wwp      <= 2'd0;
            wrp      <= 2'd0;
            rwp      <= 2'd0;
            rrp      <= 2'd0;
            wcnt     <= 3'd0;
            rcnt     <= 3'd0;
            state    <= S_IDLE;
            cnt      <= 12'd0;
            edge_cnt <= 4'd0;
            tx       <= 8'h00;
            rx       <= 8'h00;
            sck_r    <= 1'b0;
            mosi_r   <= 1'b0;
            tcnt     <= 2'd0;
        end else begin
            ack_o <= bus_go;

            // ---------------- bus register accesses ----------------
            if (bus_go) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                        2'd3: sper <= dat_i;
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= spcr;
                        2'd1: dat_o <= status;
                        2'd2: dat_o <= rmem[rrp];
                        2'd3: dat_o <= sper;
                    endcase
                end
            end

            if (!spe) begin
                // disabled: everything cleared
                wwp      <= 2'd0;
                wrp      <= 2'd0;
                rwp      <= 2'd0;
                rrp      <= 2'd0;
                wcnt     <= 3'd0;
                rcnt     <= 3'd0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
                tcnt     <= 2'd0;
                state    <= S_IDLE;
                cnt      <= 12'd0;
                edge_cnt <= 4'd0;
                sck_r    <= 1'b0;
            end else begin
                // flag clears from bus
                if (bus_go && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wfull_wr) wcol <= 1'b1;

                // write FIFO
                if (wpush) begin
                    wmem[wwp] <= dat_i;
                    wwp       <= wwp + 2'd1;
                end
                if (wpop) wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rx;
                    rwp       <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                // transfer engine
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (wpop) begin
                            edge_cnt <= 4'd0;
                            cnt      <= 12'd0;
                            state    <= S_RUN;
                            if (!cpha) begin
                                mosi_r <= wmem[wrp][7];
                                tx     <= {wmem[wrp][6:0], 1'b0};
                            end else begin
                                tx     <= wmem[wrp];
                            end
                        end
                    end
                    S_RUN: begin
                        if (edge_now) begin
                            sck_r    <= ~sck_r;
                            cnt      <= 12'd0;
                            edge_cnt <= edge_cnt + 4'd1;
                            // sample
                            if ((!cpha && !edge_cnt[0]) || (cpha && edge_cnt[0]))
                                rx <= {rx[6:0], miso_i};
                            // output
                            if ((!cpha && edge_cnt[0]) || (cpha && !edge_cnt[0])) begin
                                mosi_r <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (edge_cnt == 4'd15) state <= S_FIN;
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end
                    S_FIN: begin
                        state <= S_IDLE;
                        if (tcnt == icnt) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
