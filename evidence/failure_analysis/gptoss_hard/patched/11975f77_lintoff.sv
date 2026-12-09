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
    //===================================================================
    // Types
    //===================================================================
    typedef enum logic [1:0] {
        ST_IDLE   = 2'b00,
        ST_ACK    = 2'b01,
        ST_WAIT   = 2'b10
    } bus_state_t;

    typedef enum logic [1:0] {
        SPI_IDLE   = 2'b00,
        SPI_RUN    = 2'b01,
        SPI_DONE   = 2'b10
    } spi_state_t;

    //===================================================================
    // Registers and wires
    //===================================================================
    //--- Bus interface FSM ------------------------------------------------
    bus_state_t    bus_state, bus_state_n;
    logic [1:0]    req_addr;
    logic          req_we;
    logic [7:0]    req_data;
    logic          req_valid;

    //--- Registers -------------------------------------------------------
    logic [7:0]    spcr_reg;   // control register
    logic [7:0]    sper_reg;   // extension register
    logic          spif;       // interrupt flag
    logic          wcol;       // write‑collision flag

    //--- FIFO parameters -------------------------------------------------
    localparam int FIFO_DEPTH = 4;
    localparam int PTR_W      = $clog2(FIFO_DEPTH);

    // Write FIFO
    logic [7:0]    wf_mem [FIFO_DEPTH];
    logic [PTR_W-1:0] wf_head, wf_tail;
    logic [2:0]    wf_cnt;      // 0‑4

    // Read FIFO
    logic [7:0]    rf_mem [FIFO_DEPTH];
    logic [PTR_W-1:0] rf_head, rf_tail;
    logic [2:0]    rf_cnt;      // 0‑4

    //--- SPI transfer control -------------------------------------------
    spi_state_t    spi_state, spi_state_n;
    logic [7:0]    tx_shift;      // MOSI shift register
    logic [7:0]    rx_shift;      // MISO shift register
    logic [2:0]    bit_cnt;       // 0‑7
    logic          sck_int;       // internal toggle (0 = idle level)
    logic [15:0]   half_cnt;      // counts half‑period cycles
    logic [15:0]   half_period;   // half of the programmed period
    logic          sck_toggle;    // pulse when sck_int toggles
    logic          leading_edge;  // true when edge is away from CPOL

    //--- Helper signals --------------------------------------------------
    logic          spe;          // core enable (SPCR[6])
    logic          spie;         // interrupt enable (SPCR[7])
    logic          cpol;         // CPOL (SPCR[3])
    logic          cpha;         // CPHA (SPCR[2])
    logic [1:0]    spr;          // lower rate bits (SPCR[1:0])
    logic [1:0]    espr;         // upper rate bits (SPER[1:0])
    logic [1:0]    icnt;         // block size minus‑1 (SPER[7:6])

    //--- Rate code to period mapping --------------------------------------
    function automatic int period_from_code(logic [3:0] code);
        case (code)
            4'b0000: period_from_code = 2;
            4'b0001: period_from_code = 4;
            4'b0010: period_from_code = 8;
            4'b0011: period_from_code = 32;
            4'b0100: period_from_code = 64;
            4'b0101: period_from_code = 16;
            4'b0110: period_from_code = 128;
            4'b0111: period_from_code = 256;
            4'b1000: period_from_code = 512;
            4'b1001: period_from_code = 1024;
            4'b1010: period_from_code = 2048;
            4'b1011: period_from_code = 4096;
            default: period_from_code = 2; // unused codes never appear
        endcase
    endfunction

    //===================================================================
    // Asynchronous reset (active low)
    //===================================================================
    always_ff @(posedge clk_i or negedge rst_i) begin
        if (!rst_i) begin
            //--- Bus FSM reset ------------------------------------------------
            bus_state   <= ST_IDLE;
            req_valid   <= 1'b0;
            ack_o       <= 1'b0;

            //--- Registers reset ----------------------------------------------
            spcr_reg   <= 8'h10;   // reset value, MSTR bit (4) = 1
            sper_reg   <= 8'h00;
            spif       <= 1'b0;
            wcol       <= 1'b0;

            //--- FIFO reset ---------------------------------------------------
            wf_head    <= '0; wf_tail <= '0; wf_cnt <= 3'd0;
            rf_head    <= '0; rf_tail <= '0; rf_cnt <= 3'd0;

            //--- SPI core reset -----------------------------------------------
            spi_state  <= SPI_IDLE;
            sck_int    <= 1'b0;
            half_cnt   <= 16'd0;
            sck_o      <= 1'b0;
            mosi_o     <= 1'b0;
        end else begin
            //===================================================================
            // Bus FSM
            //===================================================================
            bus_state <= bus_state_n;
            case (bus_state)
                ST_IDLE: begin
                    ack_o <= 1'b0;
                    if (cyc_i && stb_i) begin
                        req_addr  <= adr_i;
                        req_we    <= we_i;
                        req_data  <= dat_i;
                        req_valid <= 1'b1;
                        bus_state_n <= ST_ACK;
                    end else begin
                        req_valid <= 1'b0;
                        bus_state_n <= ST_IDLE;
                    end
                end
                ST_ACK: begin
                    ack_o <= 1'b1;               // one‑cycle ack
                    // write handling (only when we_i)
                    if (req_we) begin
                        case (req_addr)
                            2'd0: begin                     // SPCR
                                // keep MSTR (bit4) as 1
                                spcr_reg <= (req_data & ~8'h10) | (spcr_reg & 8'h10);
                            end
                            2'd1: begin                     // SPSR – flag clear
                                if (req_data[7]) spif <= 1'b0;    // clear SPIF
                                if (req_data[6]) wcol <= 1'b0;    // clear WCOL
                            end
                            2'd2: begin                     // SPDR – write FIFO
                                if (wf_cnt == 3'd4) begin
                                    wcol <= 1'b1;               // set WCOL
                                end else begin
                                    wf_mem[wf_head] <= req_data;
                                    wf_head <= wf_head + 1'b1;
                                    wf_cnt  <= wf_cnt + 1'b1;
                                end
                            end
                            2'd3: begin                     // SPER
                                sper_reg <= req_data;
                            end
                            default: ; // ignore
                        endcase
                    end
                    // read handling (dat_o is combinational, see below)
                    bus_state_n <= ST_WAIT;
                end
                ST_WAIT: begin
                    ack_o <= 1'b0;
                    bus_state_n <= ST_IDLE;
                end
                default: bus_state_n <= ST_IDLE;
            endcase

            //===================================================================
            // Register derived fields
            //===================================================================
            spe   = spcr_reg[6];
            spie  = spcr_reg[7];
            cpol  = spcr_reg[3];
            cpha  = spcr_reg[2];
            spr   = spcr_reg[1:0];
            espr  = sper_reg[1:0];
            icnt  = sper_reg[7:6];

            //===================================================================
            // FIFO status flags (SPSR bits)
            //===================================================================
            // WFFULL, WFEMPTY, RFFULL, RFEMPTY are derived later

            //===================================================================
            // SPI state machine
            //===================================================================
            spi_state <= spi_state_n;
            // compute half period based on rate code
            half_period <= period_from_code({espr, spr}) >> 1; // half of full period

            case (spi_state)
                SPI_IDLE: begin
                    sck_int <= 1'b0;                     // idle level = CPOL
                    sck_o   <= cpol;                     // idle clock
                    // start a new transfer if enabled and data pending
                    if (spe && (wf_cnt != 0)) begin
                        // fetch byte from write FIFO
                        tx_shift   <= wf_mem[wf_tail];
                        wf_tail    <= wf_tail + 1'b1;
                        wf_cnt     <= wf_cnt - 1'b1;
                        bit_cnt    <= 3'd0;
                        // preload first MOSI bit for CPHA=0
                        if (!cpha) mosi_o <= wf_mem[wf_tail][7];
                        // start counting half periods
                        half_cnt   <= half_period - 1'b1;
                        spi_state_n <= SPI_RUN;
                    end else begin
                        spi_state_n <= SPI_IDLE;
                    end
                end
                SPI_RUN: begin
                    // Countdown half‑period timer
                    if (half_cnt == 0) begin
                        // toggle sck_int
                        sck_int   <= ~sck_int;
                        sck_o     <= cpol ^ sck_int;   // actual output
                        leading_edge <= (sck_o == ~cpol);
                        // edge processing
                        if (leading_edge) begin
                            // ---- Leading edge ----
                            if (!cpha) begin
                                // sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end else begin
                                // shift MOSI for next bit, output it
                                tx_shift <= {tx_shift[6:0],1'b0};
                                mosi_o   <= tx_shift[6]; // new MSB after shift
                            end
                        end else begin
                            // ---- Trailing edge ----
                            if (!cpha) begin
                                // shift MOSI for next bit, output it
                                tx_shift <= {tx_shift[6:0],1'b0};
                                mosi_o   <= tx_shift[6];
                            end else begin
                                // sample MISO
                                rx_shift[7-bit_cnt] <= miso_i;
                            end
                            // after trailing edge increment bit counter
                            if (bit_cnt == 3'd7) begin
                                // transfer completed
                                // push received byte into read FIFO
                                if (rf_cnt != 3'd4) begin
                                    rf_mem[rf_head] <= rx_shift;
                                    rf_head <= rf_head + 1'b1;
                                    rf_cnt  <= rf_cnt + 1'b1;
                                end
                                // SPIF handling – count block transfers
                                if (icnt == 2'b00) begin
                                    spif <= 1'b1; // block size 1
                                end else begin
                                    // simple counter (modulo block size)
                                    static int trans_cnt; // synthesis will infer register
                                    trans_cnt = trans_cnt + 1;
                                    if (trans_cnt == (icnt + 1)) begin
                                        spif <= 1'b1;
                                        trans_cnt = 0;
                                    end
                                end
                                // decide next action
                                if (spe && (wf_cnt != 0)) begin
                                    // start next byte immediately
                                    tx_shift   <= wf_mem[wf_tail];
                                    wf_tail    <= wf_tail + 1'b1;
                                    wf_cnt     <= wf_cnt - 1'b1;
                                    bit_cnt    <= 3'd0;
                                    // preload MOSI for CPHA=0
                                    if (!cpha) mosi_o <= wf_mem[wf_tail][7];
                                    half_cnt   <= half_period - 1'b1;
                                    spi_state_n <= SPI_RUN;
                                end else begin
                                    // no more data or disabled
                                    spi_state_n <= SPI_IDLE;
                                end
                            end else begin
                                bit_cnt    <= bit_cnt + 1'b1;
                                half_cnt   <= half_period - 1'b1;
                                spi_state_n <= SPI_RUN;
                            end
                        end
                    end else begin
                        half_cnt <= half_cnt - 1'b1;
                        spi_state_n <= SPI_RUN;
                    end
                end
                default: spi_state_n <= SPI_IDLE;
            endcase

            //===================================================================
            // SPE de‑assert handling – clear FIFOs and flags
            //===================================================================
            if (!spe) begin
                wf_head <= '0; wf_tail <= '0; wf_cnt <= 3'd0;
                rf_head <= '0; rf_tail <= '0; rf_cnt <= 3'd0;
                spif    <= 1'b0;
                wcol    <= 1'b0;
                // abort any ongoing transfer
                spi_state   <= SPI_IDLE;
                sck_int     <= 1'b0;
                sck_o       <= cpol;
                mosi_o      <= 1'b0;
            end

            //===================================================================
            // Interrupt request generation
            //===================================================================
            inta_o <= (spif && spie);

            //===================================================================
            // SPSR status bits (read‑only)
            //===================================================================
            // build SPSR on the fly for read accesses
            // bits: [7]=SPIF, [6]=WCOL, [5:4]=0, [3]=WFFULL, [2]=WFEMPTY, [1]=RFFULL, [0]=RFEMPTY
            // WFFULL when wf_cnt==4, WFEMPTY when wf_cnt==0, etc.
        end
    end

    //===================================================================
    // Read data multiplexer (combinational)
    //===================================================================
    always_comb begin
        // default
        dat_o = 8'h00;
        case (adr_i)
            2'd0: begin
                // SPCR – MSTR bit (4) forced to 1 on read
                dat_o = spcr_reg | 8'h10;
            end
            2'd1: begin
                // SPSR – assemble status
                dat_o = { spif,
                          wcol,
                          2'b00,
                          (wf_cnt == 3'd4),    // WFFULL
                          (wf_cnt == 3'd0),    // WFEMPTY
                          (rf_cnt == 3'd4),    // RFFULL
                          (rf_cnt == 3'd0) };  // RFEMPTY
            end
            2'd2: begin
                // SPDR – read from read FIFO (if not empty)
                if (rf_cnt != 0) begin
                    dat_o = rf_mem[rf_tail];
                end else begin
                    dat_o = 8'h00;
                end
            end
            2'd3: begin
                // SPER – direct read
                dat_o = sper_reg;
            end
            default: dat_o = 8'h00;
        endcase
    end

    //===================================================================
    // Pop read FIFO on read access (when ack asserted)
    //===================================================================
    always_ff @(posedge clk_i) begin
        if (ack_o && !we_i && (adr_i == 2'd2) && (rf_cnt != 0)) begin
            rf_tail <= rf_tail + 1'b1;
            rf_cnt  <= rf_cnt - 1'b1;
        end
    end

    //===================================================================
    // bus_state_n combinational next state logic
    //===================================================================
    always_comb begin
        bus_state_n = bus_state;
        case (bus_state)
            ST_IDLE: if (cyc_i && stb_i) bus_state_n = ST_ACK;
            ST_ACK:  bus_state_n = ST_WAIT;
            ST_WAIT: bus_state_n = ST_IDLE;
            default: bus_state_n = ST_IDLE;
        endcase
    end

endmodule
