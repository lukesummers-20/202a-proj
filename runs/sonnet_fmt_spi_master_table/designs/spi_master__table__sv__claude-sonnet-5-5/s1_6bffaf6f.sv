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

    typedef enum logic [0:0] {S_IDLE = 1'b0, S_RUN = 1'b1} state_t;

    state_t state;

    logic [7:0] spcr, sper;
    logic       spif, wcol;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic [7:0]  tx, rx;
    logic [10:0] cnt;
    logic [3:0]  ec;
    logic [1:0]  tcnt;

    logic spe, cpol, cpha;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];

    logic [10:0] half_m1;
    always_comb begin
        case ({sper[1:0], spcr[1:0]})
            4'd0:    half_m1 = 11'd0;
            4'd1:    half_m1 = 11'd1;
            4'd2:    half_m1 = 11'd3;
            4'd3:    half_m1 = 11'd15;
            4'd4:    half_m1 = 11'd31;
            4'd5:    half_m1 = 11'd7;
            4'd6:    half_m1 = 11'd63;
            4'd7:    half_m1 = 11'd127;
            4'd8:    half_m1 = 11'd255;
            4'd9:    half_m1 = 11'd511;
            4'd10:   half_m1 = 11'd1023;
            4'd11:   half_m1 = 11'd2047;
            default: half_m1 = 11'd0;
        endcase
    end

    logic acc, wfull, wempty, rfull, rempty;
    assign acc    = cyc_i & stb_i & ~ack_o;
    assign wfull  = (wcnt == 3'd4);
    assign wempty = (wcnt == 3'd0);
    assign rfull  = (rcnt == 3'd4);
    assign rempty = (rcnt == 3'd0);

    logic wr_spdr, wpush, wcol_set, wpop, rpop, tick, rpush;
    logic [7:0] rpush_data;
    logic [7:0] rdata;

    assign wr_spdr  = acc & we_i & (adr_i == 2'd2) & spe;
    assign wpush    = wr_spdr & ~wfull;
    assign wcol_set = wr_spdr & wfull;
    assign wpop     = spe & (state == S_IDLE) & ~wempty;
    assign rpop     = acc & ~we_i & (adr_i == 2'd2);
    assign tick     = (state == S_RUN) & (cnt == half_m1);
    assign rpush    = spe & tick & (ec == 4'd15);
    assign rpush_data = cpha ? {rx[6:0], miso_i} : rx;

    always_comb begin
        case (adr_i)
            2'd0:    rdata = {spcr[7:5], 1'b1, spcr[3:0]};
            2'd1:    rdata = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdata = rmem[rrp];
            default: rdata = sper;
        endcase
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr   <= 8'h10;
            sper   <= 8'h00;
            ack_o  <= 1'b0;
            inta_o <= 1'b0;
            dat_o  <= 8'h00;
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
            cnt    <= 11'd0;
            ec     <= 4'd0;
            tcnt   <= 2'd0;
            state  <= S_IDLE;
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
        end else begin
            ack_o  <= acc;
            inta_o <= spif & spcr[7];

            // bus register access
            if (acc) begin
                if (!we_i) dat_o <= rdata;
                else begin
                    if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end

            if (!spe) begin
                spif   <= 1'b0;
                wcol   <= 1'b0;
                wwp    <= 2'd0;
                wrp    <= 2'd0;
                rwp    <= 2'd0;
                rrp    <= 2'd0;
                wcnt   <= 3'd0;
                rcnt   <= 3'd0;
                cnt    <= 11'd0;
                ec     <= 4'd0;
                tcnt   <= 2'd0;
                state  <= S_IDLE;
                sck_o  <= 1'b0;
            end else begin
                // flag clear by SPSR write
                if (acc && we_i && adr_i == 2'd1) begin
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
                if (wpush && !wpop)      wcnt <= wcnt + 3'd1;
                else if (!wpush && wpop) wcnt <= wcnt - 3'd1;

                // read FIFO
                if (rpush) begin
                    rmem[rwp] <= rpush_data;
                    rwp <= rwp + 2'd1;
                end
                if (rpop) rrp <= rrp + 2'd1;
                if (rpush && !rpop)      rcnt <= rcnt + 3'd1;
                else if (!rpush && rpop) rcnt <= rcnt - 3'd1;

                // engine
                if (state == S_IDLE) begin
                    sck_o <= cpol;
                    cnt   <= 11'd0;
                    ec    <= 4'd0;
                    if (wpop) begin
                        if (cpha) begin
                            tx <= wmem[wrp];
                        end else begin
                            tx     <= {wmem[wrp][6:0], 1'b0};
                            mosi_o <= wmem[wrp][7];
                        end
                        state <= S_RUN;
                    end
                end else begin
                    if (tick) begin
                        cnt   <= 11'd0;
                        ec    <= ec + 4'd1;
                        sck_o <= ec[0] ? cpol : ~cpol;
                        if (!ec[0]) begin
                            if (cpha) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end else begin
                                rx <= {rx[6:0], miso_i};
                            end
                        end else begin
                            if (cpha) begin
                                rx <= {rx[6:0], miso_i};
                            end else if (ec != 4'd15) begin
                                mosi_o <= tx[7];
                                tx     <= {tx[6:0], 1'b0};
                            end
                        end
                        if (ec == 4'd15) begin
                            state <= S_IDLE;
                            if (tcnt == sper[7:6]) begin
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
            end
        end
    end

endmodule
