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
    st_t state;

    logic [7:0]  spcr, sper;
    logic        spif, wcol;
    logic [7:0]  wmem [0:3];
    logic [7:0]  rmem [0:3];
    logic [2:0]  wwp, wrp, rwp, rrp;
    logic        pend_v;
    logic [7:0]  pend, txsh, rxsh;
    logic [11:0] cnt;
    logic [3:0]  e;
    logic [1:0]  tcnt;

    logic        acc;
    logic        cpol, cpha;
    logic [11:0] hm1;
    logic        wempty, wfull, rempty, rfull;

    assign acc   = cyc_i & stb_i & ~ack_o;
    assign cpol  = spcr[3];
    assign cpha  = spcr[2];

    assign wempty = (wwp == wrp);
    assign wfull  = ((wwp ^ wrp) == 3'b100);
    assign rempty = (rwp == rrp);
    assign rfull  = ((rwp ^ rrp) == 3'b100);

    function automatic logic [11:0] half_of(input logic [3:0] rc);
        case (rc)
            4'd0:    half_of = 12'd1;
            4'd1:    half_of = 12'd2;
            4'd2:    half_of = 12'd4;
            4'd3:    half_of = 12'd16;
            4'd4:    half_of = 12'd32;
            4'd5:    half_of = 12'd8;
            4'd6:    half_of = 12'd64;
            4'd7:    half_of = 12'd128;
            4'd8:    half_of = 12'd256;
            4'd9:    half_of = 12'd512;
            4'd10:   half_of = 12'd1024;
            4'd11:   half_of = 12'd2048;
            default: half_of = 12'd1;
        endcase
    endfunction

    always_comb begin
        hm1 = half_of({sper[1:0], spcr[1:0]}) - 12'd1;
    end

    always_comb begin
        inta_o = spif & spcr[7];
    end

    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr    <= 8'h10;
            sper    <= 8'h00;
            ack_o   <= 1'b0;
            dat_o   <= 8'h00;
            sck_o   <= 1'b0;
            mosi_o  <= 1'b0;
            spif    <= 1'b0;
            wcol    <= 1'b0;
            wwp     <= 3'd0;
            wrp     <= 3'd0;
            rwp     <= 3'd0;
            rrp     <= 3'd0;
            pend_v  <= 1'b0;
            pend    <= 8'h00;
            txsh    <= 8'h00;
            rxsh    <= 8'h00;
            cnt     <= 12'd0;
            e       <= 4'd0;
            tcnt    <= 2'd0;
            state   <= S_IDLE;
        end else begin
            ack_o <= acc;

            // Register writes
            if (acc && we_i && adr_i == 2'd0)
                spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
            if (acc && we_i && adr_i == 2'd3)
                sper <= dat_i;

            // Register reads
            if (acc && !we_i) begin
                case (adr_i)
                    2'd0: dat_o <= spcr;
                    2'd1: dat_o <= {spif, wcol, 2'b00, wfull, wempty, rfull, rempty};
                    2'd2: dat_o <= rmem[rrp[1:0]];
                    2'd3: dat_o <= sper;
                endcase
            end

            if (!spcr[6]) begin
                // Core disabled: clear everything
                wwp    <= 3'd0;
                wrp    <= 3'd0;
                rwp    <= 3'd0;
                rrp    <= 3'd0;
                pend_v <= 1'b0;
                state  <= S_IDLE;
                sck_o  <= 1'b0;
                spif   <= 1'b0;
                wcol   <= 1'b0;
                tcnt   <= 2'd0;
                cnt    <= 12'd0;
                e      <= 4'd0;
            end else begin
                // Bus-side: SPDR write
                if (acc && we_i && adr_i == 2'd2) begin
                    if (wfull) begin
                        wcol <= 1'b1;
                    end else begin
                        wmem[wwp[1:0]] <= dat_i;
                        wwp <= wwp + 3'd1;
                    end
                end
                // Bus-side: SPDR read pops read FIFO
                if (acc && !we_i && adr_i == 2'd2 && !rempty)
                    rrp <= rrp + 3'd1;
                // Bus-side: SPSR write clears flags
                if (acc && we_i && adr_i == 2'd1) begin
                    if (dat_i[7]) spif <= 1'b0;
                    if (dat_i[6]) wcol <= 1'b0;
                end

                // Pull next byte from write FIFO into pending register
                if (!pend_v && !wempty && state == S_IDLE) begin
                    pend   <= wmem[wrp[1:0]];
                    pend_v <= 1'b1;
                    wrp    <= wrp + 3'd1;
                end

                // Transfer engine (last so that SPIF set wins over clear)
                case (state)
                    S_IDLE: begin
                        sck_o <= cpol;
                        if (pend_v) begin
                            state  <= S_RUN;
                            cnt    <= 12'd0;
                            e      <= 4'd0;
                            pend_v <= 1'b0;
                            if (cpha) begin
                                txsh <= pend;
                            end else begin
                                txsh   <= {pend[6:0], 1'b0};
                                mosi_o <= pend[7];
                            end
                        end
                    end

                    S_RUN: begin
                        if (cnt == hm1) begin
                            cnt   <= 12'd0;
                            sck_o <= ~sck_o;
                            e     <= e + 4'd1;
                            if (!e[0]) begin
                                // leading edge
                                if (cpha) begin
                                    mosi_o <= txsh[7];
                                    txsh   <= {txsh[6:0], 1'b0};
                                end
                            end else begin
                                // trailing edge: sample MISO
                                rxsh <= {rxsh[6:0], miso_i};
                                if (!cpha) begin
                                    mosi_o <= txsh[7];
                                    txsh   <= {txsh[6:0], 1'b0};
                                end
                            end
                            if (e == 4'd15) begin
                                state <= S_GAP;
                                rmem[rwp[1:0]] <= {rxsh[6:0], miso_i};
                                rwp <= rwp + 3'd1;
                                if (tcnt == sper[7:6]) begin
                                    tcnt <= 2'd0;
                                    spif <= 1'b1;
                                end else begin
                                    tcnt <= tcnt + 2'd1;
                                end
                            end
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end

                    S_GAP: begin
                        sck_o <= cpol;
                        if (cnt == hm1) begin
                            cnt   <= 12'd0;
                            state <= S_IDLE;
                        end else begin
                            cnt <= cnt + 12'd1;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
