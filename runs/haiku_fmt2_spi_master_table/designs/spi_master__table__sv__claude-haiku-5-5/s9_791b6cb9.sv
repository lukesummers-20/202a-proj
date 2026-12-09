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

    // ------------------------------------------------------------------
    // Internal state
    // ------------------------------------------------------------------
    logic [7:0] spcr;
    logic [7:0] sper;
    logic       ack_q;
    logic       spif;
    logic       wcol;
    logic [1:0] xcnt;
    logic       busy;
    logic [11:0] hcnt;
    logic [3:0] j;
    logic [7:0] tx_sr;
    logic [7:0] rx_sr;
    logic       sck_r;

    logic [7:0] wmem [0:3];
    logic [7:0] rmem [0:3];
    logic [1:0] wwr, wrd, rwr, rrd;
    logic [2:0] wcount, rcount;

    logic       access;
    logic       wr;
    logic       rd;
    logic       disable_now;
    logic       en;
    logic       wfull, wempty, rfull, rempty;
    logic       wpush, rpop, start, tick, complete, rpush;
    logic [3:0] code;
    logic [11:0] hmax;
    logic [7:0] rd_val;
    logic [7:0] spsr_val;

    // ------------------------------------------------------------------
    // Half-period count minus one for a rate code
    // ------------------------------------------------------------------
    function automatic logic [11:0] half_m1(input logic [3:0] c);
        case (c)
            4'b0000: half_m1 = 12'd0;     // period 2
            4'b0001: half_m1 = 12'd1;     // period 4
            4'b0010: half_m1 = 12'd3;     // period 8
            4'b0011: half_m1 = 12'd15;    // period 32
            4'b0100: half_m1 = 12'd31;    // period 64
            4'b0101: half_m1 = 12'd7;     // period 16
            4'b0110: half_m1 = 12'd63;    // period 128
            4'b0111: half_m1 = 12'd127;   // period 256
            4'b1000: half_m1 = 12'd255;   // period 512
            4'b1001: half_m1 = 12'd511;   // period 1024
            4'b1010: half_m1 = 12'd1023;  // period 2048
            4'b1011: half_m1 = 12'd2047;  // period 4096
            default: half_m1 = 12'd0;
        endcase
    endfunction

    // ------------------------------------------------------------------
    // Combinational decode
    // ------------------------------------------------------------------
    assign access      = cyc_i & stb_i & ~ack_q;
    assign wr          = access & we_i;
    assign rd          = access & ~we_i;
    assign disable_now = wr & (adr_i == 2'd0) & ~dat_i[6];
    assign en          = spcr[6] & ~disable_now;

    assign wfull  = (wcount == 3'd4);
    assign wempty = (wcount == 3'd0);
    assign rfull  = (rcount == 3'd4);
    assign rempty = (rcount == 3'd0);

    assign wpush   = en & wr & (adr_i == 2'd2) & ~wfull;
    assign rpop    = rd & (adr_i == 2'd2) & ~rempty;
    assign start   = en & ~busy & ~wempty;
    assign code    = {sper[1:0], spcr[1:0]};
    assign hmax    = half_m1(code);
    assign tick    = busy & (hcnt == hmax);
    assign complete = tick & (j == 4'd15);
    assign rpush   = en & complete;

    assign spsr_val = {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};

    always_comb begin
        case (adr_i)
            2'd0:    rd_val = spcr;
            2'd1:    rd_val = spsr_val;
            2'd2:    rd_val = rmem[rrd];
            default: rd_val = sper;
        endcase
    end

    // ------------------------------------------------------------------
    // Output assignments
    // ------------------------------------------------------------------
    assign ack_o  = ack_q;
    assign sck_o  = sck_r;
    assign mosi_o = tx_sr[7];
    assign inta_o = spif & spcr[7];

    // ------------------------------------------------------------------
    // FIFO data memories (no reset needed)
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i) begin
        if (wpush) wmem[wwr] <= dat_i;
        if (rpush) rmem[rwr] <= rx_sr;
    end

    // ------------------------------------------------------------------
    // Control logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            ack_q   <= 1'b0;
            dat_o   <= 8'h00;
            sck_r   <= 1'b0;
            busy    <= 1'b0;
            hcnt    <= '0;
            j       <= '0;
            tx_sr   <= '0;
            rx_sr   <= '0;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            xcnt    <= '0;
            wwr     <= '0;
            wrd     <= '0;
            rwr     <= '0;
            rrd     <= '0;
            wcount  <= '0;
            rcount  <= '0;
        end else begin
            ack_q <= access;

            if (rd) dat_o <= rd_val;

            if (wr && adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (wr && adr_i == 2'd3) sper <= dat_i;

            if (!en) begin
                // Disabled: abandon transfer and flush everything
                busy   <= 1'b0;
                sck_r  <= 1'b0;
                hcnt   <= '0;
                j      <= '0;
                wwr    <= '0;
                wrd    <= '0;
                wcount <= '0;
                rwr    <= '0;
                rrd    <= '0;
                rcount <= '0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                xcnt   <= '0;
            end else begin
                // Transfer engine
                if (!busy) begin
                    sck_r <= spcr[3];
                    if (start) begin
                        busy  <= 1'b1;
                        hcnt  <= '0;
                        j     <= '0;
                        tx_sr <= wmem[wrd];
                        sck_r <= ~spcr[3];
                    end
                end else if (hcnt == hmax) begin
                    hcnt <= '0;
                    j    <= j + 4'd1;
                    if (j == 4'd15) begin
                        busy  <= 1'b0;
                        sck_r <= spcr[3];
                    end else begin
                        sck_r <= ~sck_r;
                    end
                    // Sample miso at the edge producing each trailing edge
                    if (!j[0]) rx_sr <= {rx_sr[6:0], miso_i};
                    // Shift out next bit at the appropriate edge for the phase
                    if (spcr[2] ? j[0] : ~j[0]) tx_sr <= {tx_sr[6:0], 1'b0};
                end else begin
                    hcnt <= hcnt + 12'd1;
                end

                // Transfer completion: flags and FIFO bookkeeping
                if (complete) begin
                    rwr <= rwr + 2'd1;
                    if (xcnt == sper[7:6]) begin
                        spif <= 1'b1;
                        xcnt <= 2'd0;
                    end else begin
                        xcnt <= xcnt + 2'd1;
                    end
                end

                if (wpush) wwr <= wwr + 2'd1;
                if (start) wrd <= wrd + 2'd1;
                wcount <= wcount + {2'b00, wpush} - {2'b00, start};

                if (rpop) rrd <= rrd + 2'd1;
                rcount <= rcount + {2'b00, rpush} - {2'b00, rpop};

                // Bus-side flag clears (take priority over sets from events)
                if (wr && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                // Write collision
                if (wr && adr_i == 2'd2 && wfull) wcol <= 1'b1;
            end
        end
    end

endmodule
