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
    // ------------------------------------------------------------
    // Register definitions
    // ------------------------------------------------------------
    logic [7:0] spcr;   // control register
    logic [7:0] sper;   // extension register
    logic       spif;   // interrupt flag
    logic       wcol;   // write collision flag

    // ------------------------------------------------------------
    // FIFO definitions (4 entries, 8‑bit each)
    // ------------------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int FIFO_PTR_W = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0] wf_mem [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] wf_head, wf_tail;
    logic [2:0]            wf_cnt;        // 0‑4

    // Read FIFO
    logic [7:0] rf_mem [FIFO_DEPTH-1:0];
    logic [FIFO_PTR_W-1:0] rf_head, rf_tail;
    logic [2:0]            rf_cnt;        // 0‑4

    // ------------------------------------------------------------
    // Bus handling
    // ------------------------------------------------------------
    logic bus_access;
    assign bus_access = cyc_i & stb_i;

    // Ack generation (single‑cycle pulse)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) ack_o <= 1'b0;
        else begin
            if (bus_access && !ack_o) ack_o <= 1'b1;
            else                     ack_o <= 1'b0;
        end
    end

    // Write handling (synchronous, takes effect on first cycle of access)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            spcr <= 8'h10;            // reset value
            sper <= 8'h00;
            spif <= 1'b0;
            wcol <= 1'b0;
            wf_head <= '0; wf_tail <= '0; wf_cnt <= 3'd0;
            rf_head <= '0; rf_tail <= '0; rf_cnt <= 3'd0;
        end else begin
            // Special write to SPSR (address 1) clears flags
            if (bus_access && we_i && (adr_i == 2'd1)) begin
                if (dat_i[7]) spif <= 1'b0;
                if (dat_i[6]) wcol <= 1'b0;
            end

            // Normal register writes
            if (bus_access && we_i) begin
                case (adr_i)
                    2'd0: begin
                        // force MSTR (bit4) to 1 on read, keep it 1 internally as well
                        spcr <= {dat_i[7:5], 1'b1, dat_i[3:0]};
                    end
                    2'd2: begin
                        // write to SPDR → write FIFO
                        if (wf_cnt == FIFO_DEPTH) begin
                            wcol <= 1'b1;                // collision
                        end else begin
                            wf_mem[wf_tail] <= dat_i;
                            wf_tail <= wf_tail + 1'b1;
                            wf_cnt  <= wf_cnt + 1'b1;
                        end
                    end
                    2'd3: begin
                        sper <= dat_i;
                    end
                    default: ; // no action
                endcase
            end
        end
    end

    // Read handling (dat_o is combinational)
    always_comb begin
        dat_o = 8'h00;
        if (bus_access && !we_i) begin
            case (adr_i)
                2'd0: begin
                    // MSTR (bit4) always reads as 1
                    dat_o = {spcr[7:5], 1'b1, spcr[3:0]};
                end
                2'd1: begin
                    dat_o = {spif, wcol, 2'b00,
                             (wf_cnt == FIFO_DEPTH), (wf_cnt == 0),
                             (rf_cnt == FIFO_DEPTH), (rf_cnt == 0)};
                end
                2'd2: begin
                    // read from SPDR → read FIFO
                    if (rf_cnt != 0)
                        dat_o = rf_mem[rf_head];
                    else
                        dat_o = 8'h00;
                end
                2'd3: begin
                    dat_o = sper;
                end
                default: dat_o = 8'h00;
            endcase
        end
    end

    // Pop read FIFO on read of SPDR
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // already cleared in reset above
        end else begin
            if (bus_access && !we_i && (adr_i == 2'd2) && (rf_cnt != 0)) begin
                rf_head <= rf_head + 1'b1;
                rf_cnt  <= rf_cnt - 1'b1;
            end
        end
    end

    // ------------------------------------------------------------
    // Interrupt request
    // ------------------------------------------------------------
    assign inta_o = spif && spcr[7];   // SPIE && SPIF

    // ------------------------------------------------------------
    // Transfer engine
    // ------------------------------------------------------------
    typedef enum logic [1:0] {ST_IDLE, ST_ACTIVE} state_t;
    state_t          tx_state;
    logic [7:0]      shift_reg;          // transmitter shift register
    logic [7:0]      recv_reg;           // receiver shift register (assembled)
    logic [3:0]      bit_cnt;            // 0‑7
    logic            sck_reg;            // internal SCK
    logic            mosi_reg;           // internal MOSI
    logic            cpol;              // CPOL from SPCR
    logic            cpha;              // CPHA from SPCR
    logic [3:0]      rate_code;         // {ESPR,SPR}
    int               period;            // full SCK period in clk cycles
    int               half_period;       // half period
    int               half_cnt;          // countdown to next edge
    logic            edge_leading;      // 1 = leading edge this toggle
    logic [1:0]      icnt;               // ICNT from SPER
    int               block_cnt;         // transfers in current block

    // Compute derived control signals
    assign cpol      = spcr[3];
    assign cpha      = spcr[2];
    assign rate_code = {sper[1:0], spcr[1:0]};
    assign icnt      = sper[7:6];

    // Period lookup (returns even number)
    function automatic int get_period(input logic [3:0] code);
        case (code)
            4'b0000: get_period = 2;
            4'b0001: get_period = 4;
            4'b0010: get_period = 8;
            4'b0011: get_period = 32;
            4'b0100: get_period = 64;
            4'b0101: get_period = 16;
            4'b0110: get_period = 128;
            4'b0111: get_period = 256;
            4'b1000: get_period = 512;
            4'b1001: get_period = 1024;
            4'b1010: get_period = 2048;
            4'b1011: get_period = 4096;
            default: get_period = 2;
        endcase
    endfunction

    // Update period when rate code changes or when core is enabled
    always_comb begin
        period      = get_period(rate_code);
        half_period = period >> 1;          // guaranteed integer
    end

    // Core enable handling and FIFO reset
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            tx_state        <= ST_IDLE;
            sck_reg         <= 1'b0;
            mosi_reg        <= 1'b0;
            shift_reg       <= 8'h00;
            recv_reg        <= 8'h00;
            bit_cnt         <= 4'd0;
            half_cnt        <= 0;
            block_cnt       <= 0;
            spif            <= 1'b0;
            // FIFOs cleared in reset block above
        end else begin
            // SPE deasserted → abort operation, clear FIFOs and flags
            if (!spcr[6]) begin
                // idle SCK = low (spec says sck_o = 0 when disabled)
                sck_reg   <= 1'b0;
                mosi_reg  <= 1'b0;
                tx_state  <= ST_IDLE;
                wf_head   <= '0; wf_tail <= '0; wf_cnt <= 3'd0;
                rf_head   <= '0; rf_tail <= '0; rf_cnt <= 3'd0;
                spif      <= 1'b0;
                wcol      <= 1'b0;
                block_cnt <= 0;
            end else begin
                // Normal enabled operation
                case (tx_state)
                    ST_IDLE: begin
                        // ensure SCK rests at CPOL when idle
                        sck_reg <= cpol;
                        // start new transfer if data available
                        if (wf_cnt != 0) begin
                            // load shift register from write FIFO
                            shift_reg   <= wf_mem[wf_head];
                            wf_head     <= wf_head + 1'b1;
                            wf_cnt      <= wf_cnt - 1'b1;
                            // initialise bit counter
                            bit_cnt     <= 4'd7;
                            recv_reg    <= 8'h00;
                            // MOSI preparation depending on CPHA
                            if (cpha == 1'b0) begin
                                // CPHA = 0 : first bit must be present before leading edge
                                mosi_reg <= wf_mem[wf_head][7];
                            end else begin
                                // CPHA = 1 : MOSI will be set on first leading edge
                                mosi_reg <= 1'b0;
                            end
                            half_cnt    <= half_period - 1;
                            tx_state    <= ST_ACTIVE;
                        end else begin
                            // stay idle, SCK at CPOL
                            sck_reg <= cpol;
                            mosi_reg <= 1'b0;
                        end
                    end
                    ST_ACTIVE: begin
                        // Countdown to next SCK toggle
                        if (half_cnt == 0) begin
                            // toggle SCK
                            sck_reg <= ~sck_reg;
                            // Determine edge type (leading if old SCK == CPOL)
                            edge_leading = (sck_reg == cpol); // sck_reg is old value before toggle
                            // Handle edge actions
                            if (cpha == 1'b0) begin
                                // CPHA = 0
                                if (edge_leading) begin
                                    // leading edge: sample MISO
                                    recv_reg[bit_cnt] <= miso_i;
                                end else begin
                                    // trailing edge: shift MOSI for next bit
                                    if (bit_cnt != 0) begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                        mosi_reg <= shift_reg[bit_cnt-1];
                                    end else begin
                                        // last trailing edge, transfer complete
                                        // push received byte into read FIFO
                                        if (rf_cnt != FIFO_DEPTH) begin
                                            rf_mem[rf_tail] <= recv_reg;
                                            rf_tail          <= rf_tail + 1'b1;
                                            rf_cnt           <= rf_cnt + 1'b1;
                                        end
                                        // block counter handling for SPIF
                                        block_cnt <= block_cnt + 1;
                                        if (block_cnt == (icnt + 1)) begin
                                            spif    <= 1'b1;
                                            block_cnt <= 0;
                                        end
                                        // decide next action
                                        if (wf_cnt != 0) begin
                                            // start another transfer immediately
                                            shift_reg   <= wf_mem[wf_head];
                                            wf_head     <= wf_head + 1'b1;
                                            wf_cnt      <= wf_cnt - 1'b1;
                                            bit_cnt     <= 4'd7;
                                            recv_reg    <= 8'h00;
                                            // prepare MOSI for next byte
                                            if (cpha == 1'b0) begin
                                                mosi_reg <= wf_mem[wf_head][7];
                                            end else begin
                                                mosi_reg <= 1'b0;
                                            end
                                            half_cnt    <= half_period - 1;
                                            // stay in ACTIVE state (SCK will toggle again)
                                        end else begin
                                            // no more data: go idle
                                            tx_state <= ST_IDLE;
                                            sck_reg  <= cpol;
                                        end
                                    end
                                end
                            end else begin
                                // CPHA = 1
                                if (edge_leading) begin
                                    // leading edge: output MOSI bit
                                    mosi_reg <= shift_reg[bit_cnt];
                                end else begin
                                    // trailing edge: sample MISO then advance bit counter
                                    recv_reg[bit_cnt] <= miso_i;
                                    if (bit_cnt != 0) begin
                                        bit_cnt <= bit_cnt - 1'b1;
                                    end else begin
                                        // last trailing edge, transfer complete
                                        if (rf_cnt != FIFO_DEPTH) begin
                                            rf_mem[rf_tail] <= recv_reg;
                                            rf_tail          <= rf_tail + 1'b1;
                                            rf_cnt           <= rf_cnt + 1'b1;
                                        end
                                        // block counter handling
                                        block_cnt <= block_cnt + 1;
                                        if (block_cnt == (icnt + 1)) begin
                                            spif    <= 1'b1;
                                            block_cnt <= 0;
                                        end
                                        // prepare next byte if any
                                        if (wf_cnt != 0) begin
                                            shift_reg   <= wf_mem[wf_head];
                                            wf_head     <= wf_head + 1'b1;
                                            wf_cnt      <= wf_cnt - 1'b1;
                                            bit_cnt     <= 4'd7;
                                            recv_reg    <= 8'h00;
                                            // MOSI will be set on next leading edge
                                            half_cnt    <= half_period - 1;
                                        end else begin
                                            tx_state <= ST_IDLE;
                                            sck_reg  <= cpol;
                                        end
                                    end
                                end
                            end
                            // reload half‑period counter
                            half_cnt <= half_period - 1;
                        end else begin
                            half_cnt <= half_cnt - 1;
                        end
                    end
                endcase
            end
        end
    end

    // Drive output ports
    assign sck_o  = sck_reg;
    assign mosi_o = mosi_reg;

endmodule
