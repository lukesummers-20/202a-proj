//==============================================================================
// Module: cvdp_copilot_apb_gpio
// Description: APB-compatible GPIO controller with configurable width,
//              per-pin direction control, and per-pin edge/level interrupts.
//
// Register Map (byte offsets, word-aligned, paddr[7:2] used for decode):
//   0x00 GPIO_IN    (RO) Synchronized gpio_in value (zero-extended)
//   0x04 GPIO_OUT  (RW) Output data register -> gpio_out
//   0x08 GPIO_OE   (RW) Output enable register -> gpio_enable (1=output, 0=input)
//   0x0C GPIO_IEN  (RW) Interrupt enable per pin (1=enabled)
//   0x10 GPIO_ITYPE(RW) Interrupt sensitivity (0=edge, 1=level)
//   0x14 GPIO_IPOL (RW) Interrupt polarity
//                        Edge mode : 1=rising edge,  0=falling edge
//                        Level mode: 1=active-high,  0=active-low
//   0x18 GPIO_ISTAT(RO) Current per-pin interrupt status (gpio_int)
//   Any other address: reads return 0, writes have no effect.
//
// Timing:
//   - All state updates occur on the rising edge of pclk.
//   - APB writes take effect on the rising edge that ends the ACCESS phase
//     (psel & penable & pwrite).
//   - APB reads are combinational from the register state while psel is
//     asserted and pwrite is low.
//   - pready is always 1 (no wait states); pslverr is always 0.
//
// Synchronization:
//   - gpio_in passes through a two-stage synchronizer (sync_ff1 -> sync_ff2).
//   - Edge detection uses a further delayed copy (prev_in) of the synchronized
//     input.
//
// Interrupts:
//   - gpio_int[i] is combinational from the synchronized input, the previous
//     synchronized sample (edge modes), the interrupt enable, type and
//     polarity registers.
//   - comb_int is the OR of all gpio_int bits. Since comb_int is a logical OR,
//     simultaneous interrupts on multiple pins are all reported in gpio_int;
//     lower-numbered pins have precedence only in the sense that they are
//     reported in the lower bits of GPIO_ISTAT.
//
// Reset:
//   - preset_n is an active-low asynchronous reset. All registers, the
//     synchronizers and the previous-sample register reset to 0.
//==============================================================================

module cvdp_copilot_apb_gpio #(
    parameter int GPIO_WIDTH = 8
) (
    // Clock and reset
    input  logic                    pclk,
    input  logic                    preset_n,

    // APB interface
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
    output logic [GPIO_WIDTH-1:0]   gpio_int,
    output logic                    comb_int
);

    //--------------------------------------------------------------------------
    // Register word-index enumeration (paddr[7:2])
    //--------------------------------------------------------------------------
    typedef enum logic [5:0] {
        REG_GPIO_IN    = 6'h00, // 0x00
        REG_GPIO_OUT   = 6'h01, // 0x04
        REG_GPIO_OE    = 6'h02, // 0x08
        REG_GPIO_IEN   = 6'h03, // 0x0C
        REG_GPIO_ITYPE = 6'h04, // 0x10
        REG_GPIO_IPOL  = 6'h05, // 0x14
        REG_GPIO_ISTAT = 6'h06  // 0x18
    } reg_addr_e;

    //--------------------------------------------------------------------------
    // Internal registers
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] reg_out;     // 0x04
    logic [GPIO_WIDTH-1:0] reg_oe;      // 0x08
    logic [GPIO_WIDTH-1:0] reg_ien;     // 0x0C
    logic [GPIO_WIDTH-1:0] reg_itype;   // 0x10 (0=edge, 1=level)
    logic [GPIO_WIDTH-1:0] reg_ipol;    // 0x14

    logic [GPIO_WIDTH-1:0] sync_ff1;    // first synchronizer stage
    logic [GPIO_WIDTH-1:0] sync_ff2;    // second synchronizer stage (synchronized input)
    logic [GPIO_WIDTH-1:0] prev_in;     // previous synchronized sample for edge detect

    logic [GPIO_WIDTH-1:0] rising_edge;
    logic [GPIO_WIDTH-1:0] falling_edge;
    logic [GPIO_WIDTH-1:0] edge_int;
    logic [GPIO_WIDTH-1:0] level_int;

    //--------------------------------------------------------------------------
    // APB control
    //--------------------------------------------------------------------------
    logic apb_write_en;
    logic apb_read_en;

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    assign apb_write_en = psel & penable & pwrite;
    assign apb_read_en  = psel & ~pwrite;

    //--------------------------------------------------------------------------
    // Two-stage input synchronizer and edge-detect history
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            sync_ff1 <= '0;
            sync_ff2 <= '0;
            prev_in  <= '0;
        end else begin
            sync_ff1 <= gpio_in;
            sync_ff2 <= sync_ff1;
            prev_in  <= sync_ff2;
        end
    end

    //--------------------------------------------------------------------------
    // APB register writes
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out   <= '0;
            reg_oe    <= '0;
            reg_ien   <= '0;
            reg_itype <= '0;
            reg_ipol  <= '0;
        end else if (apb_write_en) begin
            unique case (paddr[7:2])
                REG_GPIO_OUT:   reg_out   <= pwdata[GPIO_WIDTH-1:0];
                REG_GPIO_OE:    reg_oe    <= pwdata[GPIO_WIDTH-1:0];
                REG_GPIO_IEN:   reg_ien   <= pwdata[GPIO_WIDTH-1:0];
                REG_GPIO_ITYPE: reg_itype <= pwdata[GPIO_WIDTH-1:0];
                REG_GPIO_IPOL:  reg_ipol  <= pwdata[GPIO_WIDTH-1:0];
                default: ; // GPIO_IN and GPIO_ISTAT are read-only; undefined addresses ignored
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // APB register reads (combinational, zero for undefined addresses)
    //--------------------------------------------------------------------------
    always_comb begin
        prdata = 32'h0000_0000;
        if (apb_read_en) begin
            unique case (paddr[7:2])
                REG_GPIO_IN:    prdata = 32'(sync_ff2);
                REG_GPIO_OUT:   prdata = 32'(reg_out);
                REG_GPIO_OE:    prdata = 32'(reg_oe);
                REG_GPIO_IEN:   prdata = 32'(reg_ien);
                REG_GPIO_ITYPE: prdata = 32'(reg_itype);
                REG_GPIO_IPOL:  prdata = 32'(reg_ipol);
                REG_GPIO_ISTAT: prdata = 32'(gpio_int);
                default:        prdata = 32'h0000_0000;
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // GPIO outputs
    //--------------------------------------------------------------------------
    assign gpio_out    = reg_out;
    assign gpio_enable = reg_oe;

    //--------------------------------------------------------------------------
    // Interrupt generation
    //--------------------------------------------------------------------------
    always_comb begin
        rising_edge  = sync_ff2 & ~prev_in;
        falling_edge = ~sync_ff2 & prev_in;

        // Edge mode: polarity selects rising (1) or falling (0) edge
        edge_int  = (reg_ipol & rising_edge) | (~reg_ipol & falling_edge);

        // Level mode: polarity selects active-high (1) or active-low (0) level
        level_int = (reg_ipol & sync_ff2) | (~reg_ipol & ~sync_ff2);

        // Per-pin interrupt: enabled, and sensitivity selected by reg_itype
        gpio_int  = reg_ien & ((reg_itype & level_int) | (~reg_itype & edge_int));
    end

    assign comb_int = |gpio_int;

endmodule
