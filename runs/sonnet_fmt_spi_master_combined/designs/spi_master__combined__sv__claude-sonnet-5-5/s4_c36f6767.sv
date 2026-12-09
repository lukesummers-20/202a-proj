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

    state_t      state;
    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [10:0] cnt;
    logic [3:0]  eidx;
    logic [7:0]  tx, rx;
    logic [1:0]  tcount;

    logic [7:0]  wmem [0:3];
    logic [7:0]  rmem [0:3];
    logic [1:0]  wwp, wrp, rwp, rrp;
    logic [2:0]  wcnt, rcnt;

    logic spe, cpol, cpha, spie;
    assign spe  = spcr[6];
    assign spie = spcr[7];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic wempty, wfull, rempty, rfull;
    assign wempty = (wcnt == 3'd0);
    assign wfull  = (wcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);

    logic [10:0] half;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    half = 11'd0;
            4'd1:    half = 11'd1;
            4'd2:    half = 11'd3;
            4'd3:    half = 11'd15;
            4'd4:    half = 11'd31;
            4'd5:    half = 11'd7;
            4'd6:    half = 11'd63;
            4'd7:    half = 11'd127;
            4'd8:    half = 11'd255;
            4'd9:    half = 11'd511;
            4'd10:   half = 11'd1023;
            default: half = 11'd2047;
        endcase
    end

    logic acc, wr_spdr, wpush, rd_spdr, rpop, wpop, rpush, edge_now, last_edge;
    assign acc       = cyc_i & stb_i & ~ack_o;
    assign wr_spdr   = acc & we_i & (adr_i == 2'd2) & spe;
    assign wpush     = wr_spdr & ~wfull;
    assign rd_spdr   = acc & ~we_i & (adr_i == 2'd2);
    assign rpop      = rd_spdr & ~rempty;
    assign wpop      = (state == S_IDLE) & spe & ~wempty;
    assign edge_now  = (state == S_RUN) & spe & (cnt == 11'd0);
    assign last_edge = edge_now & (eidx == 4'd15);
    assign rpush     = last_edge;

    logic [7:0] rxn, rdata;
    assign rxn   = {rx[6:0], miso_i};
    assign rdata = cpha ? rxn : rx;

    // memories
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (rpush) rmem[rwp] <= rdata;
    end

    logic [7:0] spsr;
    assign spsr = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            dat_o  <= 8'h00;
            spif   <= 1'b0;
            wcol   <= 1'b0;
            state  <= S_IDLE;
            cnt    <= 11'd0;
            eidx   <= 4'd0;
            tx     <= 8'h00;
            rx     <= 8'h00;
            tcount <= 2'd0;
            mosi_o <= 1'b0;
            sck_o  <= 1'b0;
            wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
            wcnt <= 3'd0; rcnt <= 3'd0;
        end else begin
            ack_o <= acc;

            // bus accesses
            if (acc) begin
                if (we_i) begin
                    case (adr_i)
                        2'd0: spcr <= dat_i;
                        2'd3: sper <= dat_i;
                        2'd1: begin
                            if (dat_i[7]) spif <= 1'b0;
                            if (dat_i[6]) wcol <= 1'b0;
                        end
                        default: ;
                    endcase
                end else begin
                    case (adr_i)
                        2'd0: dat_o <= {spcr[7:5], 1'b1, spcr[3:0]};
                        2'd1: dat_o <= spsr;
                        2'd2: dat_o <= rmem[rrp];
                        default: dat_o <= sper;
                    endcase
                end
            end

            if (!spe) begin
                state  <= S_IDLE;
                sck_o  <= 1'b0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcount <= 2'd0;
                eidx   <= 4'd0;
                wwp <= 2'd0; wrp <= 2'd0; rwp <= 2'd0; rrp <= 2'd0;
                wcnt <= 3'd0; rcnt <= 3'd0;
            end else begin
                // write collision
                if (wr_spdr & wfull) wcol <= 1'b1;

                // FIFO bookkeeping
                if (wpush) wwp <= wwp + 2'd1;
                if (wpop)  wrp <= wrp + 2'd1;
                wcnt <= wcnt + {2'b00, wpush} - {2'b00, wpop};
                if (rpush) rwp <= rwp + 2'd1;
                if (rpop)  rrp <= rrp + 2'd1;
                rcnt <= rcnt + {2'b00, rpush} - {2'b00, rpop};

                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (wpop) begin
                            state <= S_RUN;
                            cnt   <= half;
                            eidx  <= 4'd0;
                            if (cpha) begin
                                tx <= wmem[wrp];
                            end else begin
                                tx     <= {wmem[wrp][6:0], 1'b0};
                                mosi_o <= wmem[wrp][7];
                            end
                        end
                    end
                    S_RUN: begin
                        if (cnt == 11'd0) begin
                            sck_o <= ~sck_o;
                            eidx  <= eidx + 4'd1;
                            cnt   <= half;
                            if (eidx[0] == cpha) begin
                                rx <= rxn;
                            end else begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                            if (eidx == 4'd15) begin
                                state <= S_IDLE;
                                if (tcount == sper[7:6]) begin
                                    spif   <= 1'b1;
                                    tcount <= 2'd0;
                                end else begin
                                    tcount <= tcount + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt - 11'd1;
                        end
                    end
                    default: state <= S_IDLE;
                endcase
            end
        end
    end

    always_comb begin
        inta_o = spif & spie;
    end

endmodule
