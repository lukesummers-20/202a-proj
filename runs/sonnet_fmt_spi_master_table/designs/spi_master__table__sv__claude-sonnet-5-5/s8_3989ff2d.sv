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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_GAP} st_t;

    // registers
    logic [7:0] spcr, sper;
    logic       spif, wcol;
    st_t        st;
    logic [10:0] cnt;
    logic [3:0]  e;
    logic [7:0]  tx, rx;
    logic [1:0]  tcnt;

    // FIFOs
    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwp, wrp, rwp, rrp;
    logic [2:0] wcnt, rcnt;

    logic spe, cpol, cpha;
    logic [3:0] code;
    assign spe  = spcr[6];
    assign cpol = spcr[3];
    assign cpha = spcr[2];
    assign code = {sper[1:0], spcr[1:0]};

    function automatic logic [10:0] half_m1(input logic [3:0] c);
        case (c)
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
    endfunction

    // bus decode
    logic acc, wr_spcr, wr_spsr, wr_spdr, rd_spdr, spe_n;
    always_comb begin
        acc     = cyc_i & stb_i & ~ack_o;
        wr_spcr = acc & we_i  & (adr_i == 2'd0);
        wr_spsr = acc & we_i  & (adr_i == 2'd1);
        wr_spdr = acc & we_i  & (adr_i == 2'd2);
        rd_spdr = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);
        spe_n   = wr_spcr ? dat_i[6] : spe;
    end

    logic wfull, wempty, rfull, rempty;
    always_comb begin
        wfull  = (wcnt == 3'd4);
        wempty = (wcnt == 3'd0);
        rfull  = (rcnt == 3'd4);
        rempty = (rcnt == 3'd0);
    end

    logic tick, done, start, wpush;
    always_comb begin
        tick  = (cnt == half_m1(code));
        done  = (st == S_GAP) && tick && spe;
        start = spe && !wempty && ((st == S_IDLE) || done);
        wpush = wr_spdr && spe && !wfull;
    end

    // read data mux
    logic [7:0] rdval;
    always_comb begin
        case (adr_i)
            2'd0:    rdval = spcr;
            2'd1:    rdval = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
            2'd2:    rdval = rmem[rrp];
            default: rdval = sper;
        endcase
    end

    always_comb inta_o = spif & spcr[7];

    // bus-side registers
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr  <= 8'h10;
            sper  <= 8'h00;
            ack_o <= 1'b0;
            dat_o <= 8'h00;
        end else begin
            ack_o <= acc;
            if (acc) begin
                dat_o <= rdval;
                if (we_i) begin
                    if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    if (adr_i == 2'd3) sper <= dat_i;
                end
            end
        end
    end

    // FIFO memories (no reset)
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwp] <= dat_i;
        if (done)  rmem[rwp] <= rx;
    end

    // core
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spif  <= 1'b0;
            wcol  <= 1'b0;
            st    <= S_IDLE;
            cnt   <= 11'd0;
            e     <= 4'd0;
            tx    <= 8'd0;
            rx    <= 8'd0;
            tcnt  <= 2'd0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            sck_o <= 1'b0;
            mosi_o <= 1'b0;
        end else if (!spe_n) begin
            spif  <= 1'b0;
            wcol  <= 1'b0;
            st    <= S_IDLE;
            cnt   <= 11'd0;
            e     <= 4'd0;
            tcnt  <= 2'd0;
            wwp   <= 2'd0;
            wrp   <= 2'd0;
            rwp   <= 2'd0;
            rrp   <= 2'd0;
            wcnt  <= 3'd0;
            rcnt  <= 3'd0;
            sck_o <= 1'b0;
        end else begin
            // write FIFO bookkeeping
            if (wpush) wwp <= wwp + 2'd1;
            if (start) wrp <= wrp + 2'd1;
            wcnt <= wcnt + {2'b00, wpush} - {2'b00, start};

            // read FIFO bookkeeping
            if (done)    rwp <= rwp + 2'd1;
            if (rd_spdr) rrp <= rrp + 2'd1;
            rcnt <= rcnt + {2'b00, done} - {2'b00, rd_spdr};

            // flags
            if (done && (tcnt == sper[7:6])) begin
                spif <= 1'b1;
                tcnt <= 2'd0;
            end else begin
                if (done) tcnt <= tcnt + 2'd1;
                if (wr_spsr && dat_i[7]) spif <= 1'b0;
            end

            if (wr_spdr && wfull) wcol <= 1'b1;
            else if (wr_spsr && dat_i[6]) wcol <= 1'b0;

            // engine
            case (st)
                S_IDLE: begin
                    sck_o <= cpol;
                    cnt   <= 11'd0;
                    if (start) begin
                        tx     <= wmem[wrp];
                        mosi_o <= wmem[wrp][7];
                        e      <= 4'd0;
                        st     <= S_RUN;
                    end
                end
                S_RUN: begin
                    if (tick) begin
                        cnt   <= 11'd0;
                        sck_o <= ~sck_o;
                        e     <= e + 4'd1;
                        if (e == 4'd15) st <= S_GAP;
                        if (!cpha) begin
                            if (!e[0]) rx <= {rx[6:0], miso_i};
                            else begin
                                tx     <= {tx[6:0], 1'b0};
                                mosi_o <= tx[6];
                            end
                        end else begin
                            if (!e[0]) mosi_o <= tx[7];
                            else begin
                                rx <= {rx[6:0], miso_i};
                                tx <= {tx[6:0], 1'b0};
                            end
                        end
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
                default: begin // S_GAP
                    if (tick) begin
                        cnt <= 11'd0;
                        if (start) begin
                            tx     <= wmem[wrp];
                            mosi_o <= wmem[wrp][7];
                            e      <= 4'd0;
                            st     <= S_RUN;
                        end else begin
                            st <= S_IDLE;
                        end
                    end else begin
                        cnt <= cnt + 11'd1;
                    end
                end
            endcase
        end
    end

endmodule
