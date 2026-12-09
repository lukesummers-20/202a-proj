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

    typedef enum logic {IDLE_S = 1'b0, BUSY_S = 1'b1} xstate_t;

    xstate_t      st;
    logic [7:0]   spcr, sper;
    logic         spif, wcol;
    logic [3:0]   edge_idx;
    logic [11:0]  hcnt;
    logic [7:0]   txsh, rxsh;
    logic [1:0]   tcnt;
    logic [2:0]   wcnt, rcnt;
    logic [1:0]   wwp, wrp, rwp, rrp;
    logic [7:0]   wmem [0:3];
    logic [7:0]   rmem [0:3];

    logic         acc;
    logic         spe, cpol, cpha;
    logic [3:0]   code;
    logic [11:0]  half;
    logic [7:0]   rdata;
    logic         wpush, wpop, rpush, rpop;
    logic [7:0]   rxbyte;
    logic [2:0]   wcnt_n, rcnt_n;
    logic [1:0]   wwp_n, wrp_n, rwp_n, rrp_n;

    // Bus access qualified so that each access is taken exactly once
    always_comb begin
        acc = cyc_i & stb_i & ~ack_o;
    end

    always_comb begin
        spe  = spcr[6];
        cpol = spcr[3];
        cpha = spcr[2];
        code = {sper[1:0], spcr[1:0]};
    end

    always_comb begin
        case (code)
            4'b0000: half = 12'd1;
            4'b0001: half = 12'd2;
            4'b0010: half = 12'd4;
            4'b0011: half = 12'd16;
            4'b0100: half = 12'd32;
            4'b0101: half = 12'd8;
            4'b0110: half = 12'd64;
            4'b0111: half = 12'd128;
            4'b1000: half = 12'd256;
            4'b1001: half = 12'd512;
            4'b1010: half = 12'd1024;
            4'b1011: half = 12'd2048;
            default: half = 12'd1;
        endcase
    end

    always_comb begin
        rxbyte = {rxsh[6:0], miso_i};
    end

    // Read multiplexer
    always_comb begin
        case (adr_i)
            2'd0: rdata = spcr;
            2'd1: rdata = {spif, wcol, 2'b00, (wcnt == 3'd4), (wcnt == 3'd0),
                           (rcnt == 3'd4), (rcnt == 3'd0)};
            2'd2: rdata = (rcnt != 3'd0) ? rmem[rrp] : 8'h00;
            2'd3: rdata = sper;
            default: rdata = 8'h00;
        endcase
    end

    // FIFO control
    always_comb begin
        wpush = acc & we_i & (adr_i == 2'd2) & spe & (wcnt != 3'd4);
        wpop  = (st == IDLE_S) & spe & (wcnt != 3'd0);
        rpush = (st == BUSY_S) & spe & (hcnt == half - 12'd1) & (edge_idx == 4'd15);
        rpop  = acc & ~we_i & (adr_i == 2'd2) & (rcnt != 3'd0);

        wcnt_n = wcnt + {2'b00, wpush} - {2'b00, wpop};
        wwp_n  = wwp + {1'b0, wpush};
        wrp_n  = wrp + {1'b0, wpop};
        rcnt_n = rcnt + {2'b00, rpush} - {2'b00, rpop};
        rwp_n  = rwp + {1'b0, rpush};
        rrp_n  = rrp + {1'b0, rpop};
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
            sck_o  <= 1'b0;
            mosi_o <= 1'b0;
            st     <= IDLE_S;
            edge_idx <= 4'd0;
            hcnt   <= 12'd0;
            txsh   <= 8'h00;
            rxsh   <= 8'h00;
            tcnt   <= 2'd0;
            wcnt   <= 3'd0;
            rcnt   <= 3'd0;
            wwp    <= 2'd0;
            wrp    <= 2'd0;
            rwp    <= 2'd0;
            rrp    <= 2'd0;
        end else begin
            ack_o  <= cyc_i & stb_i & ~ack_o;
            inta_o <= spif & spcr[7];

            if (acc) dat_o <= rdata;

            // Bus register writes
            if (acc && we_i) begin
                if (adr_i == 2'd0) spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                if (adr_i == 2'd3) sper <= dat_i;
                if (adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end
                if (adr_i == 2'd2 && spe && (wcnt == 3'd4)) wcol <= 1'b1;
            end

            // Transfer engine (later assignments override earlier ones)
            if (!spe) begin
                st       <= IDLE_S;
                sck_o    <= 1'b0;
                edge_idx <= 4'd0;
                hcnt     <= 12'd0;
                tcnt     <= 2'd0;
                spif     <= 1'b0;
                wcol     <= 1'b0;
            end else begin
                if (st == IDLE_S) begin
                    sck_o <= cpol;
                    if (wpop) begin
                        st       <= BUSY_S;
                        edge_idx <= 4'd0;
                        hcnt     <= 12'd0;
                        if (!cpha) begin
                            mosi_o <= wmem[wrp][7];
                            txsh   <= {wmem[wrp][6:0], 1'b0};
                        end else begin
                            txsh   <= wmem[wrp];
                        end
                    end
                end else if (hcnt == half - 12'd1) begin
                    hcnt     <= 12'd0;
                    sck_o    <= ~sck_o;
                    edge_idx <= edge_idx + 4'd1;
                    if (edge_idx[0]) rxsh <= {rxsh[6:0], miso_i};
                    if (edge_idx[0] ^ cpha) begin
                        mosi_o <= txsh[7];
                        txsh   <= {txsh[6:0], 1'b0};
                    end
                    if (edge_idx == 4'd15) begin
                        st <= IDLE_S;
                        if (tcnt == sper[7:6]) begin
                            spif <= 1'b1;
                            tcnt <= 2'd0;
                        end else begin
                            tcnt <= tcnt + 2'd1;
                        end
                    end
                end else begin
                    hcnt <= hcnt + 12'd1;
                end
            end

            // FIFO state
            wcnt <= spe ? wcnt_n : 3'd0;
            wwp  <= spe ? wwp_n  : 2'd0;
            wrp  <= spe ? wrp_n  : 2'd0;
            rcnt <= spe ? rcnt_n : 3'd0;
            rwp  <= spe ? rwp_n  : 2'd0;
            rrp  <= spe ? rrp_n  : 2'd0;

            if (wpush) wmem[wwp] <= dat_i;
            if (rpush) rmem[rwp] <= rxbyte;
        end
    end

endmodule
