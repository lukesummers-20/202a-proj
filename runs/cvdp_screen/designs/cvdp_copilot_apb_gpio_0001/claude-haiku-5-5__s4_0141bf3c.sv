//==============================================================================
// Module: cvdp_copilot_apb_gpio
// Description: Parameterized APB-compatible GPIO controller.
//   - Bidirectional GPIO control (gpio_enable: 1 = output, 0 = input)
//   - Two-stage synchronized GPIO input sampling
//   - Per-pin interrupt generation with edge or level sensitivity and polarity
//   - Combined interrupt output (comb_int = OR of all gpio_int bits)
//
// Register Map (paddr[7:2] word index, byte address = {paddr, 2'b00}):
//   0x00 GPIO_IN_DATA   (RO) Synchronized gpio_in
//   0x04 GPIO_OUT_DATA  (RW) Output data register -> gpio_out
//   0x08 GPIO_OUT_EN    (RW) Direction register   -> gpio_enable (1=out, 0=in)
//   0x0C GPIO_INT_EN    (RW) Per-pin interrupt enable (1=enabled)
//   0x10 GPIO_INT_TYPE  (RW) Per-pin sensitivity (1=edge, 0=level)
//   0x14 GPIO_INT_POL   (RW) Per-pin polarity
//                            Edge mode : 1=rising edge,  0=falling edge
//                            Level mode: 1=active-high,  0=active-low
//   0x18 GPIO_INT_STATE (RO) Current per-pin interrupt status (gpio_int)
//   Any other address: read returns 0, write has no effect.
//
// Timing / Protocol:
//   - pready is always 1 (no wait states).
//   - pslverr is always 0.
//   - Writes are committed on the rising edge of pclk when
//     psel & penable & pwrite are all high (ACCESS phase).
//   - Reads are combinational from the addressed register when
//     psel is high and pwrite is low.
//   - Interrupt outputs are combinational functions of registered state,
//     so they respond within the cycle in which the synchronized input
//     changes. Edge detection compares the current synchronized input
//     against the value sampled in the previous clock cycle.
//   - Interrupts are not latched; gpio_int reflects the live condition.
//   - Simultaneous interrupts are all reported in their respective bits of
//     gpio_int; comb_int is their OR. Lower-numbered GPIO bits take
//     precedence when a single-slot consumer must select one source
//     (priority encoding is left to the consumer; the vector is complete).
//
// Reset:
//   - preset_n is an active-low asynchronous reset. All registers,
//     synchronizer stages and edge-detection history reset to 0.
//
// Constraints:
//   - GPIO_WIDTH must be in the range 1..32 (APB data width is 32 bits).
//==============================================================================

module cvdp_copilot_apb_gpio #(
  parameter int GPIO_WIDTH = 8
) (
  // Clock and reset
  input  logic                   pclk,
  input  logic                   preset_n,

  // APB slave interface
  input  logic                   psel,
  input  logic [7:2]             paddr,
  input  logic                   penable,
  input  logic                   pwrite,
  input  logic [31:0]            pwdata,
  output logic [31:0]            prdata,
  output logic                   pready,
  output logic                   pslverr,

  // GPIO interface
  input  logic [GPIO_WIDTH-1:0]  gpio_in,
  output logic [GPIO_WIDTH-1:0]  gpio_out,
  output logic [GPIO_WIDTH-1:0]  gpio_enable,

  // Interrupt interface
  output logic [GPIO_WIDTH-1:0]  gpio_int,
  output logic                   comb_int
);

  //----------------------------------------------------------------------------
  // Register address enumeration (word index on paddr[7:2])
  //----------------------------------------------------------------------------
  typedef enum logic [7:2] {
    ADDR_IN_DATA   = 6'h00, // 0x00
    ADDR_OUT_DATA  = 6'h01, // 0x04
    ADDR_OUT_EN    = 6'h02, // 0x08
    ADDR_INT_EN    = 6'h03, // 0x0C
    ADDR_INT_TYPE  = 6'h04, // 0x10
    ADDR_INT_POL   = 6'h05, // 0x14
    ADDR_INT_STATE = 6'h06  // 0x18
  } reg_addr_e;

  //----------------------------------------------------------------------------
  // Internal registers
  //----------------------------------------------------------------------------
  logic [GPIO_WIDTH-1:0] reg_out;       // 0x04
  logic [GPIO_WIDTH-1:0] reg_en;        // 0x08
  logic [GPIO_WIDTH-1:0] reg_int_en;    // 0x0C
  logic [GPIO_WIDTH-1:0] reg_int_type;  // 0x10 : 1 = edge, 0 = level
  logic [GPIO_WIDTH-1:0] reg_int_pol;   // 0x14 : edge: 1=rise,0=fall; level: 1=high,0=low

  logic [GPIO_WIDTH-1:0] sync_ff1;      // Synchronizer stage 1
  logic [GPIO_WIDTH-1:0] sync_ff2;      // Synchronizer stage 2
  logic [GPIO_WIDTH-1:0] sync_prev;     // Previous synchronized value (edge detect)

  logic [GPIO_WIDTH-1:0] rise_det;
  logic [GPIO_WIDTH-1:0] fall_det;
  logic [GPIO_WIDTH-1:0] edge_hit;
  logic [GPIO_WIDTH-1:0] level_hit;

  //----------------------------------------------------------------------------
  // Fixed APB responses
  //----------------------------------------------------------------------------
  assign pready  = 1'b1;
  assign pslverr = 1'b0;

  //----------------------------------------------------------------------------
  // Direct GPIO outputs
  //----------------------------------------------------------------------------
  assign gpio_out    = reg_out;
  assign gpio_enable = reg_en;

  //----------------------------------------------------------------------------
  // Input synchronization (two-stage) and edge-detection history
  //----------------------------------------------------------------------------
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

  //----------------------------------------------------------------------------
  // APB write logic
  //----------------------------------------------------------------------------
  wire apb_write = psel & penable & pwrite;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) begin
      reg_out      <= '0;
      reg_en       <= '0;
      reg_int_en   <= '0;
      reg_int_type <= '0;
      reg_int_pol  <= '0;
    end else if (apb_write) begin
      case (paddr)
        ADDR_OUT_DATA: reg_out      <= pwdata[GPIO_WIDTH-1:0];
        ADDR_OUT_EN:   reg_en       <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_EN:   reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_TYPE: reg_int_type <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_POL:  reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
        default: ; // Read-only or undefined addresses: write has no effect
      endcase
    end
  end

  //----------------------------------------------------------------------------
  // Interrupt generation
  //   Edge mode  : rise_det / fall_det between sync_ff2 and sync_prev.
  //                Selected by reg_int_pol (1 = rising, 0 = falling).
  //   Level mode : sync_ff2 compared against the level selected by reg_int_pol
  //                (1 = active-high, 0 = active-low).
  //   Output is masked by reg_int_en.
  //----------------------------------------------------------------------------
  always_comb begin
    rise_det  = sync_ff2 & ~sync_prev;
    fall_det  = ~sync_ff2 & sync_prev;

    edge_hit  = reg_int_pol & rise_det | ~reg_int_pol & fall_det;
    level_hit = reg_int_pol & sync_ff2 | ~reg_int_pol & ~sync_ff2;

    gpio_int  = reg_int_en & (reg_int_type & edge_hit | ~reg_int_type & level_hit);
  end

  assign comb_int = |gpio_int;

  //----------------------------------------------------------------------------
  // APB read logic (combinational, zero-extended to 32 bits)
  //----------------------------------------------------------------------------
  always_comb begin
    prdata = '0;
    if (psel && !pwrite) begin
      case (paddr)
        ADDR_IN_DATA:   prdata = {{(32-GPIO_WIDTH){1'b0}}, sync_ff2};
        ADDR_OUT_DATA:  prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_out};
        ADDR_OUT_EN:    prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_en};
        ADDR_INT_EN:    prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_en};
        ADDR_INT_TYPE:  prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_type};
        ADDR_INT_POL:   prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_pol};
        ADDR_INT_STATE: prdata = {{(32-GPIO_WIDTH){1'b0}}, gpio_int};
        default:        prdata = '0; // Undefined address
      endcase
    end
  end

endmodule
