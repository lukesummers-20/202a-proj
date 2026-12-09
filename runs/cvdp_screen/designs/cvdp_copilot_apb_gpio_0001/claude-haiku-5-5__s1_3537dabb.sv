// =============================================================================
// Module    : cvdp_copilot_apb_gpio
// Description: APB-compatible configurable-width GPIO controller with
//              bidirectional control, edge/level interrupt generation, and
//              two-stage input synchronization.
//
// Assumptions (per specification):
//   - pready is always high (no wait states).
//   - pslverr is always low (no error responses).
//   - Register accesses occur in the APB ACCESS phase (psel & penable).
//   - Reads are combinational from the addressed register while psel is high
//     and pwrite is low.
//
// Register Map (byte offsets, paddr[7:2] used for decode):
//   0x00  GPIO Input Data        (RO) Synchronized gpio_in
//   0x04  GPIO Output Data       (RW) Drives gpio_out
//   0x08  GPIO Output Enable     (RW) gpio_enable: 1 = output, 0 = input
//   0x0C  GPIO Interrupt Enable  (RW) 1 = interrupt enabled for pin
//   0x10  GPIO Interrupt Type    (RW) 1 = edge-sensitive, 0 = level-sensitive
//   0x14  GPIO Interrupt Polarity(RW) Edge mode : 1 = rising,  0 = falling
//                                     Level mode: 1 = high,    0 = low
//   0x18  GPIO Interrupt State   (RO) Current per-pin interrupt status
//
// Interrupt Behaviour:
//   gpio_int[i] = int_en[i] & condition[i], where
//     condition = edge match  (rising/falling per polarity) when type = 1
//               = level match (high/low per polarity)       when type = 0
//   Edge detection compares the synchronized input against its previous
//   sample, so both edges can be detected by configuring the polarity
//   appropriately. Simultaneous interrupts are all reported individually in
//   the interrupt state register; comb_int is their OR, so no pin is masked.
//   Lower-numbered pins retain precedence in any priority-based consumer
//   because the state register is bit-ordered (bit 0 = GPIO 0).
//
// Reset: asynchronous, active-low (preset_n). All registers and outputs
//        reset to 0.
// =============================================================================

module cvdp_copilot_apb_gpio #(
    parameter int GPIO_WIDTH = 8
) (
    // Clock and reset
    input  logic                    pclk,
    input  logic                    preset_n,

    // APB slave interface
    input  logic                    psel,
    input  logic [7:2]              paddr,
    input  logic                    penable,
    input  logic                    pwrite,
    input  logic [31:0]             pwdata,
    output logic [31:0]             prdata,
    output logic                    pready,
    output logic                    pslverr,

    // GPIO interface
    input  logic [GPIO_WIDTH-1:0]   gpio_in,
    output logic [GPIO_WIDTH-1:0]   gpio_out,
    output logic [GPIO_WIDTH-1:0]   gpio_enable,

    // Interrupt outputs
    output logic [GPIO_WIDTH-1:0]   gpio_int,
    output logic                    comb_int
);

    // -------------------------------------------------------------------------
    // Register address enumeration (word-aligned, indexed by paddr[7:2])
    // -------------------------------------------------------------------------
    typedef enum logic [5:0] {
        ADDR_IN    = 6'h00, // 0x00 GPIO Input Data        (RO)
        ADDR_OUT   = 6'h01, // 0x04 GPIO Output Data       (RW)
        ADDR_OE    = 6'h02, // 0x08 GPIO Output Enable     (RW)
        ADDR_IEN   = 6'h03, // 0x0C GPIO Interrupt Enable  (RW)
        ADDR_ITYPE = 6'h04, // 0x10 GPIO Interrupt Type    (RW)
        ADDR_IPOL  = 6'h05, // 0x14 GPIO Interrupt Polarity(RW)
        ADDR_ISTAT = 6'h06  // 0x18 GPIO Interrupt State   (RO)
    } apb_addr_e;

    // -------------------------------------------------------------------------
    // Internal registers
    // -------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] reg_out;
    logic [GPIO_WIDTH-1:0] reg_oe;
    logic [GPIO_WIDTH-1:0] reg_ien;
    logic [GPIO_WIDTH-1:0] reg_itype;
    logic [GPIO_WIDTH-1:0] reg_ipol;

    // Input synchronization and edge detection
    logic [GPIO_WIDTH-1:0] sync_ff1;
    logic [GPIO_WIDTH-1:0] sync_ff2;
    logic [GPIO_WIDTH-1:0] sync_prev;

    // Interrupt condition signals
    logic [GPIO_WIDTH-1:0] rise_det;
    logic [GPIO_WIDTH-1:0] fall_det;
    logic [GPIO_WIDTH-1:0] edge_match;
    logic [GPIO_WIDTH-1:0] lvl_match;
    logic [GPIO_WIDTH-1:0] int_cond;

    // Write strobe
    logic wr_en;
    logic rd_en;

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    assign wr_en = psel & penable & pwrite;
    assign rd_en = psel & ~pwrite;

    // -------------------------------------------------------------------------
    // Two-stage input synchronizer with one-cycle history for edge detection
    // -------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            sync_ff1  <= '0;
            sync_ff2  <= '0;
            sync_prev <= '0;
        end else begin
            sync_ff1  <= gpio_in;
            sync_ff2  <= sync_ff1;
            sync_prev <= sync_ff2;
        end
    end

    // -------------------------------------------------------------------------
    // APB register write logic
    // -------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out   <= '0;
            reg_oe    <= '0;
            reg_ien   <= '0;
            reg_itype <= '0;
            reg_ipol  <= '0;
        end else if (wr_en) begin
            case (paddr)
                ADDR_OUT:   reg_out   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_OE:    reg_oe    <= pwdata[GPIO_WIDTH-1:0];
                ADDR_IEN:   reg_ien   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_ITYPE: reg_itype <= pwdata[GPIO_WIDTH-1:0];
                ADDR_IPOL:  reg_ipol  <= pwdata[GPIO_WIDTH-1:0];
                default: ; // ADDR_IN, ADDR_ISTAT (read-only) and undefined addresses: no effect
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Interrupt condition generation (bitwise)
    // -------------------------------------------------------------------------
    always_comb begin
        rise_det   = sync_ff2 & ~sync_prev;
        fall_det   = ~sync_ff2 & sync_prev;

        // Edge mode: polarity 1 -> rising edge, polarity 0 -> falling edge
        edge_match = (reg_ipol & rise_det) | (~reg_ipol & fall_det);

        // Level mode: polarity 1 -> high level, polarity 0 -> low level
        lvl_match  = (reg_ipol & sync_ff2) | (~reg_ipol & ~sync_ff2);

        // Select sensitivity mode per pin: type 1 = edge, type 0 = level
        int_cond   = (reg_itype & edge_match) | (~reg_itype & lvl_match);

        // Mask with per-pin interrupt enable
        gpio_int   = reg_ien & int_cond;
        comb_int   = |gpio_int;
    end

    // -------------------------------------------------------------------------
    // APB register read logic (undefined addresses and non-selected return 0)
    // -------------------------------------------------------------------------
    always_comb begin
        prdata = 32'h0;
        if (rd_en) begin
            case (paddr)
                ADDR_IN:    prdata = 32'(sync_ff2);
                ADDR_OUT:   prdata = 32'(reg_out);
                ADDR_OE:    prdata = 32'(reg_oe);
                ADDR_IEN:   prdata = 32'(reg_ien);
                ADDR_ITYPE: prdata = 32'(reg_itype);
                ADDR_IPOL:  prdata = 32'(reg_ipol);
                ADDR_ISTAT: prdata = 32'(gpio_int);
                default:    prdata = 32'h0;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // GPIO output drive
    // -------------------------------------------------------------------------
    assign gpio_out    = reg_out;
    assign gpio_enable = reg_oe;

endmodule
