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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} st_t;

    st_t        state;
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    logic [7:0] wmem [4];
    logic [7:0] rmem [4];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;
    logic [7:0] sr, rx;
    logic [3:0] n;
    logic [10:0] cnt;
    logic [1:0] tcount;
    logic       sck_r;

    logic       spe, cpol, cpha, spie;
    logic       bus_en, wr_en, rd_en;
    logic       wfull, wempty, rfull, rempty;
    logic       wpush, wpop, rpush, rpop, wcol_set;
    logic [10:0] hp_m1;
    logic [7:0] rd_val;
    logic [7:0] spsr_val;

    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    assign bus_en = cyc_i & stb_i & ~ack_o;
    assign wr_en  = bus_en & we_i;
    assign rd_en  = bus_en & ~we_i;

    assign wpush    = wr_en & (adr_i == 2'd2) & spe & ~wfull;
    assign wcol_set = wr_en & (adr_i == 2'd2) & spe & wfull;
    assign wpop     = (state == S_IDLE) & spe & ~wempty;
    assign rpush    = (state == S_DONE) & spe;
    assign rpop     = rd_en & (adr_i == 2'd2) & ~rempty;

    assign spsr_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'b0000: hp_m1 = 11'd0;
            4'b0001: hp_m1 = 11'd1;
            4'b0010: hp_m1 = 11'd3;
            4'b0011: hp_m1 = 11'd15;
            4'b0100: hp_m1 = 11'd31;
            4'b0101: hp_m1 = 11'd7;
            4'b0110: hp_m1 = 11'd63;
            4'b0111: hp_m1 = 11'd127;
            4'b1000: hp_m1 = 11'd255;
            4'b1001: hp_m1 = 11'd511;
            4'b1010: hp_m1 = 11'd1023;
            4'b1011: hp_m1 = 11'd2047;
            default: hp_m1 = 11'd0;
        endcase
    end

    always_comb begin
        case (adr_i)
            2'd0:    rd_val = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rd_val = spsr_val;
            2'd2:    rd_val = rmem[rrp];
            default: rd_val = sper;
        endcase
    end

    assign inta_o = spif & spie;
    assign sck_o  = spe & sck_r;

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            state  <= S_IDLE;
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
            sr     <= 8'h00;
            rx     <= 8'h00;
            n      <= 4'd0;
            cnt    <= 11'd0;
            tcount <= 2'd0;
            sck_r  <= 1'b0;
            mosi_o <= 1'b0;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
        end else begin
            ack_o <= bus_en;

            if (rd_en)
                dat_o <= rd_val;

            // register writes
            if (wr_en) begin
                if (adr_i == 2'd0) spcr <= dat_i;
                if (adr_i == 2'd3) sper <= dat_i;
            end

            if (!spe) begin
                state  <= S_IDLE;
                wwp    <= 2'd0;
                wrp    <= 2'd0;
                rwp    <= 2'd0;
                rrp    <= 2'd0;
                wcnt   <= 3'd0;
                rcnt   <= 3'd0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcount <= 2'd0;
                sck_r  <= cpol;
            end else begin
                // flag clears from bus
                if (wr_en && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (wcol_set) wcol <= 1'b1;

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
                case (state)
                    S_IDLE: begin
                        sck_r <= cpol;
                        if (!wempty) begin
                            n   <= 4'd0;
                            cnt <= hp_m1;
                            if (cpha) begin
                                sr <= wmem[wrp];
                            end else begin
                                mosi_o <= wmem[wrp][7];
                                sr     <= {wmem[wrp][6:0], 1'b0};
                            end
                            state <= S_RUN;
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            cnt   <= hp_m1;
                            sck_r <= ~sck_r;
                            n     <= n + 4'd1;
                            if (n[0] == cpha) begin
                                rx <= {rx[6:0], miso_i};
                            end else begin
                                mosi_o <= sr[7];
                                sr     <= {sr[6:0], 1'b0};
                            end
                            if (n == 4'd15) state <= S_DONE;
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: begin // S_DONE
                        if (tcount == sper[7:6]) begin
                            tcount <= 2'd0;
                            spif   <= 1'b1;
                        end else begin
                            tcount <= tcount + 2'd1;
                        end
                        state <= S_IDLE;
                    end
                endcase
            end
        end
    end

endmodule
