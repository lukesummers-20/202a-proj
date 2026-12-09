/* verilator lint_off BLKANDNBLK */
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
    // --------------------------------------------------------------------
    // Register definitions
    // SPCR (address 0)
    typedef struct packed {
        logic [1:0]  SPR;      // bits 1:0
        logic        CPHA;     // bit 2
        logic        CPOL;     // bit 3
        logic        MSTR;     // bit 4 (reads 1)
        logic        reserved; // bit 5
        logic        SPE;      // bit 6
        logic        SPIE;     // bit 7
    } spcr_t;
    spcr_t spcr_q, spcr_d;

    // SPSR (address 1) – status register (read‑only except clear bits)
    typedef struct packed {
        logic        RFEMPTY; // bit 7
        logic        RFFULL;  // bit 6
        logic        WFEMPTY; // bit 5
        logic        WFFULL;  // bit 4
        logic [1:0]  zero;    // bits 3:2 always zero
        logic        WCOL;    // bit 1
        logic        SPIF;    // bit 0
    } spsr_t;
    spsr_t spsr_q, spsr_d;

    // SPER (address 3)
    typedef struct packed {
        logic [1:0]  ESPR;    // bits 7:6
        logic [3:0]  reserved; // bits 5:2
        logic [1:0]  ICNT;    // bits 1:0
    } sper_t;
    sper_t sper_q, sper_d;

    // --------------------------------------------------------------------
    // FIFO definitions (4‑entry)
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W = 2; // 2 bits for 0‑3 indexing

    // Write FIFO
    logic [7:0] wfifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0] wwr_ptr, wrd_ptr;
    logic [2:0]      wcnt; // 0‑4

    // Read FIFO
    logic [7:0] rfifo_mem [FIFO_DEPTH];
    logic [PTR_W-1:0] rwr_ptr, rrd_ptr;
    logic [2:0]      rcnt; // 0‑4

    // --------------------------------------------------------------------
    // Bus request detection
    logic request;
    assign request = cyc_i && stb_i;

    // --------------------------------------------------------------------
    // Acknowledge generation
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            ack_o <= 1'b0;
        else
            ack_o <= request && !ack_o;
    end

    // --------------------------------------------------------------------
    // Register write handling (only on ack_o)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            // reset values
            spcr_q <= '{SPR:2'b00, CPHA:1'b0, CPOL:1'b0, MSTR:1'b1,
                       reserved:1'b0, SPE:1'b0, SPIE:1'b0};
            spsr_q <= '{RFEMPTY:1'b1, RFFULL:1'b0, WFEMPTY:1'b1,
                       WFFULL:1'b0, zero:2'b00, WCOL:1'b0, SPIF:1'b0};
            sper_q <= '{ESPR:2'b00, reserved:4'b0000, ICNT:2'b00};
            // FIFOs cleared
            wwr_ptr <= 0; wrd_ptr <= 0; wcnt <= 0;
            rwr_ptr <= 0; rrd_ptr <= 0; rcnt <= 0;
        end else begin
            // default keep values
            spcr_q <= spcr_q;
            spsr_q <= spsr_q;
            sper_q <= sper_q;

            // Bus write
            if (ack_o && we_i) begin
                unique case (adr_i)
                    2'd0: begin // SPCR
                        spcr_q.SPR      <= dat_i[1:0];
                        spcr_q.CPHA     <= dat_i[2];
                        spcr_q.CPOL     <= dat_i[3];
                        // MSTR forced to 1 – ignore write
                        spcr_q.reserved <= dat_i[5];
                        spcr_q.SPE      <= dat_i[6];
                        spcr_q.SPIE     <= dat_i[7];
                    end
                    2'd1: begin // SPSR – only clear bits
                        if (dat_i[7]) spsr_q.SPIF <= 1'b0;
                        if (dat_i[6]) spsr_q.WCOL <= 1'b0;
                    end
                    2'd2: begin // SPDR – write FIFO
                        if (wcnt < FIFO_DEPTH) begin
                            wfifo_mem[wwr_ptr] <= dat_i;
                            wwr_ptr <= wwr_ptr + 1'b1;
                            wcnt    <= wcnt + 1'b1;
                        end else begin
                            spsr_q.WCOL <= 1'b1; // write collision
                        end
                    end
                    2'd3: begin // SPER
                        sper_q.ESPR    <= dat_i[7:6];
                        sper_q.reserved<= dat_i[5:2];
                        sper_q.ICNT    <= dat_i[1:0];
                    end
                    default: ;
                endcase
            end

            // Bus read – nothing to modify registers
        end
    end

    // --------------------------------------------------------------------
    // Bus read data (combinational)
    always_comb begin
        unique case (adr_i)
            2'd0: dat_o = {spcr_q.SPIE, spcr_q.SPE, spcr_q.reserved,
                           1'b1, // MSTR reads 1
                           spcr_q.CPOL, spcr_q.CPHA,
                           spcr_q.SPR};
            2'd1: dat_o = {spsr_q.RFEMPTY, spsr_q.RFFULL,
                           spsr_q.WFEMPTY, spsr_q.WFFULL,
                           spsr_q.zero,
                           spsr_q.WCOL, spsr_q.SPIF};
            2'd2: begin
                // read FIFO – only when ack_o && !we_i
                if (ack_o && !we_i && rcnt != 0) begin
                    dat_o = rfifo_mem[rrd_ptr];
                end else begin
                    dat_o = 8'h00;
                end
            end
            2'd3: dat_o = {sper_q.ESPR, sper_q.reserved, sper_q.ICNT};
            default: dat_o = 8'h00;
        endcase
    end

    // --------------------------------------------------------------------
    // Read FIFO pop on read transaction
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            rwr_ptr <= 0; rrd_ptr <= 0; rcnt <= 0;
        end else begin
            if (ack_o && !we_i && adr_i == 2'd2 && rcnt != 0) begin
                rrd_ptr <= rrd_ptr + 1'b1;
                rcnt    <= rcnt - 1'b1;
            end
        end
    end

    // --------------------------------------------------------------------
    // Status flags update (FIFO empty/full)
    always_comb begin
        spsr_d = spsr_q;
        spsr_d.WFEMPTY = (wcnt == 0);
        spsr_d.WFFULL  = (wcnt == FIFO_DEPTH);
        spsr_d.RFEMPTY = (rcnt == 0);
        spsr_d.RFFULL  = (rcnt == FIFO_DEPTH);
    end

    // --------------------------------------------------------------------
    // SPI clock generation and transfer engine
    // --------------------------------------------------------------------
    // Rate code mapping (ESPR:SPR) → period in clk_i cycles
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
            default: get_period = 2; // undefined codes – treat as fastest
        endcase
    endfunction

    // Transfer state machine
    typedef enum logic [1:0] {
        IDLE,
        LOAD,
        ACTIVE
    } tx_state_e;

    tx_state_e tx_state_q, tx_state_d;

    logic [7:0] shift_reg_q, shift_reg_d;
    logic [2:0] bit_cnt_q, bit_cnt_d; // counts bits left (0‑8)
    logic [12:0] half_cnt_q, half_cnt_d; // counter for half‑period
    logic        sck_reg_q, sck_reg_d;
    logic        mosi_reg_q, mosi_reg_d;

    // Transfer count for interrupt block
    logic [2:0] tx_block_cnt_q, tx_block_cnt_d; // enough for up to 5

    // --------------------------------------------------------------------
    // Combinational next‑state logic
    logic  leading_edge; // moved decl
    always_comb begin
        // defaults – hold
        tx_state_d   = tx_state_q;
        shift_reg_d  = shift_reg_q;
        bit_cnt_d    = bit_cnt_q;
        half_cnt_d   = half_cnt_q;
        sck_reg_d    = sck_reg_q;
        mosi_reg_d   = mosi_reg_q;
        tx_block_cnt_d = tx_block_cnt_q;

        // default sck idle
        if (!spcr_q.SPE)
            sck_reg_d = spcr_q.CPOL;
        // default MOSI idle (retain previous)
        // --------------------------------------------------------
        case (tx_state_q)
            IDLE: begin
                if (spcr_q.SPE && wcnt != 0) begin
                    // start new transfer
                    tx_state_d = LOAD;
                end
            end
            LOAD: begin
                // Load next byte from write FIFO
                shift_reg_d = wfifo_mem[wrd_ptr];
                // pop write FIFO
                // (deferred to sequential block to avoid race)
                bit_cnt_d   = 3'd8;
                // initialise sck to idle (CPOL) then after 1 half‑period start toggling
                sck_reg_d   = spcr_q.CPOL;
                // schedule first toggle after half_cnt
                half_cnt_d  = (get_period({sper_q.ESPR, spcr_q.SPR}) >> 1) - 1;
                // set MOSI initial value for CPHA=0 (first bit must be present)
                if (!spcr_q.CPHA) begin
                    mosi_reg_d = shift_reg_d[7];
                end else begin
                    mosi_reg_d = 1'b0;
                end
                tx_state_d = ACTIVE;
            end
            ACTIVE: begin
                // countdown half period
                if (half_cnt_q == 0) begin
                    // toggle SCK
                    sck_reg_d = ~sck_reg_q;
                    half_cnt_d = (get_period({sper_q.ESPR, spcr_q.SPR}) >> 1) - 1;

                    // Determine edge type
                    // leading edge = transition towards !CPOL
                    // trailing edge = transition towards CPOL
                    leading_edge = (sck_reg_d != spcr_q.CPOL); // new state is not idle => leading

                    // Process edge according to CPHA
                    if (leading_edge) begin
                        if (spcr_q.CPHA == 1'b0) begin
                            // Sample MISO
                            shift_reg_d = {shift_reg_q[6:0], miso_i};
                        end else begin
                            // Output MOSI
                            mosi_reg_d = shift_reg_q[7];
                            shift_reg_d = {shift_reg_q[6:0], 1'b0};
                            bit_cnt_d = bit_cnt_q - 1'b1;
                        end
                    end else begin // trailing edge
                        if (spcr_q.CPHA == 1'b0) begin
                            // Output MOSI
                            mosi_reg_d = shift_reg_q[7];
                            shift_reg_d = {shift_reg_q[6:0], 1'b0};
                            bit_cnt_d = bit_cnt_q - 1'b1;
                        end else begin
                            // Sample MISO
                            shift_reg_d = {shift_reg_q[6:0], miso_i};
                        end
                    end

                    // Check if byte finished
                    if (bit_cnt_q == 1) begin
                        // Transfer complete at next cycle (after this edge)
                        // push received byte into read FIFO
                        if (rcnt < FIFO_DEPTH) begin
                            rfifo_mem[rwr_ptr] = shift_reg_d; // shift_reg already contains received byte
                            rwr_ptr = rwr_ptr + 1'b1;
                        end
                        // update block counter and possibly set SPIF
                        if (tx_block_cnt_q == (sper_q.ICNT)) begin
                            spsr_d.SPIF = 1'b1;
                            tx_block_cnt_d = 3'd0;
                        end else begin
                            tx_block_cnt_d = tx_block_cnt_q + 1'b1;
                        end
                        // Dequeue write FIFO (pop)
                        // (handled in sequential block after this combinational)
                        // Prepare for next byte or idle
                        if (wcnt != 0) begin
                            // more data – stay in LOAD next cycle
                            tx_state_d = LOAD;
                        end else begin
                            tx_state_d = IDLE;
                        end
                    end
                end else begin
                    half_cnt_d = half_cnt_q - 1'b1;
                end
            end
            default: ;
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential updates
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            tx_state_q      <= IDLE;
            shift_reg_q     <= 8'h00;
            bit_cnt_q       <= 3'd0;
            half_cnt_q      <= 13'd0;
            sck_reg_q       <= 1'b0;
            mosi_reg_q      <= 1'b0;
            tx_block_cnt_q  <= 3'd0;
            // FIFO pointers already reset in reset block above
        end else begin
            // Update state machine
            tx_state_q      <= tx_state_d;
            shift_reg_q     <= shift_reg_d;
            bit_cnt_q       <= bit_cnt_d;
            half_cnt_q      <= half_cnt_d;
            sck_reg_q       <= sck_reg_d;
            mosi_reg_q      <= mosi_reg_d;
            tx_block_cnt_q  <= tx_block_cnt_d;

            // Write FIFO pop after a transfer finished (when we moved to LOAD or IDLE)
            if (tx_state_q == ACTIVE && tx_state_d != ACTIVE && wcnt != 0) begin
                // Pop one element (the one we just loaded)
                wrd_ptr <= wrd_ptr + 1'b1;
                wcnt    <= wcnt - 1'b1;
            end
        end
    end

    // --------------------------------------------------------------------
    // Output assignments
    assign sck_o  = sck_reg_q;
    assign mosi_o = mosi_reg_q;

    // --------------------------------------------------------------------
    // Interrupt output (one‑cycle delay acceptable)
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            inta_o <= 1'b0;
        else
            inta_o <= (spcr_q.SPIE && spsr_q.SPIF);
    end

    // --------------------------------------------------------------------
    // Update status register from combinational logic
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i)
            spsr_q <= '{RFEMPTY:1'b1, RFFULL:1'b0, WFEMPTY:1'b1,
                       WFFULL:1'b0, zero:2'b00, WCOL:1'b0, SPIF:1'b0};
        else
            spsr_q <= spsr_d;
    end

    // --------------------------------------------------------------------
    // Write FIFO pointers update on write (separate from sequential pop)
    // Already handled in write block above; no extra sequential logic needed.

    // --------------------------------------------------------------------
    // Read FIFO pointer update on pop (already in sequential block above)

endmodule
