// -----------------------------------------------------------------------------
// cvdp_copilot_apb_gpio
// -----------------------------------------------------------------------------
// APB-compatible GPIO peripheral with configurable width.
//
// Register map (byte addresses; paddr[7:2] carries the word index):
//   0x00 : GPIO Input Data          (RO) - synchronized gpio_in
//   0x04 : GPIO Output Data         (RW) - drives gpio_out
//   0x08 : GPIO Output Enable       (RW) - drives gpio_enable (1 = output)
//   0x0C : GPIO Interrupt Enable    (RW) - 1 = interrupt enabled
//   0x10 : GPIO Interrupt Type      (RW) - 1 = edge sensitive, 0 = level
//   0x14 : GPIO Interrupt Polarity  (RW) - 0 = active-high / rising edge
//                                          1 = active-low  / falling edge
//   0x18 : GPIO Interrupt State     (RO) - current interrupt status
//
// Notes:
//   * pready is tied high (no wait states), pslverr is tied low.
//   * Undefined addresses read as 0; writes to them have no effect.
//   * GPIO_WIDTH is expected to be in the range 1..32.
// -----------------------------------------------------------------------------
module cvdp_copilot_apb_gpio #(
  parameter int GPIO_WIDTH = 8
) (
  // APB interface
  input  logic                  pclk,
  input  logic                  preset_n,
  input  logic                  psel,
  input  logic [7:2]            paddr,
  input  logic                  penable,
  input  logic                  pwrite,
  input  logic [31:0]           pwdata,
  output logic [31:0]           prdata,
  output logic                  pready,
  output logic                  pslverr,

  // GPIO interface
  input  logic [GPIO_WIDTH-1:0] gpio_in,
  output logic [GPIO_WIDTH-1:0] gpio_out,
  output logic [GPIO_WIDTH-1:0] gpio_enable,
  output logic [GPIO_WIDTH-1:0] gpio_int,
  output logic                  comb_int
);

  // ---------------------------------------------------------------------------
  // Register address indices (paddr[7:2])
  // ---------------------------------------------------------------------------
  typedef enum logic [5:0] {
    ADDR_DATA_IN   = 6'h00,  // 0x00
    ADDR_DATA_OUT  = 6'h01,  // 0x04
    ADDR_OUT_EN    = 6'h02,  // 0x08
    ADDR_INT_EN    = 6'h03,  // 0x0C
    ADDR_INT_TYPE  = 6'h04,  // 0x10
    ADDR_INT_POL   = 6'h05,  // 0x14
    ADDR_INT_STATE = 6'h06   // 0x18
  } reg_addr_e;

  // ---------------------------------------------------------------------------
  // Internal signals
  // ---------------------------------------------------------------------------
  logic [GPIO_WIDTH-1:0] sync_ff1;
  logic [GPIO_WIDTH-1:0] sync_ff2;

  logic [GPIO_WIDTH-1:0] reg_out;
  logic [GPIO_WIDTH-1:0] reg_out_en;
  logic [GPIO_WIDTH-1:0] reg_int_en;
  logic [GPIO_WIDTH-1:0] reg_int_type;
  logic [GPIO_WIDTH-1:0] reg_int_pol;
  logic [GPIO_WIDTH-1:0] reg_int_state;

  logic [GPIO_WIDTH-1:0] pol_adj_in;
  logic [GPIO_WIDTH-1:0] pol_adj_in_dly;
  logic [GPIO_WIDTH-1:0] edge_detect;
  logic [GPIO_WIDTH-1:0] raw_int;
  logic [GPIO_WIDTH-1:0] masked_int;

  logic                  apb_write;
  logic                  apb_read;
  logic [31:0]           read_mux;
  logic [31:0]           prdata_q;

  // ---------------------------------------------------------------------------
  // APB fixed responses
  // ---------------------------------------------------------------------------
  assign pready  = 1'b1;
  assign pslverr = 1'b0;

  // ---------------------------------------------------------------------------
  // Two-stage synchronizer for gpio_in
  // ---------------------------------------------------------------------------
  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) begin
      sync_ff1 <= '0;
      sync_ff2 <= '0;
    end else begin
      sync_ff1 <= gpio_in;
      sync_ff2 <= sync_ff1;
    end
  end

  // ---------------------------------------------------------------------------
  // APB write logic (ACCESS phase)
  // ---------------------------------------------------------------------------
  assign apb_write = psel & penable & pwrite;
  assign apb_read  = psel & ~pwrite;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) begin
      reg_out      <= '0;
      reg_out_en   <= '0;
      reg_int_en   <= '0;
      reg_int_type <= '0;
      reg_int_pol  <= '0;
    end else if (apb_write) begin
      case (paddr)
        ADDR_DATA_OUT : reg_out      <= pwdata[GPIO_WIDTH-1:0];
        ADDR_OUT_EN   : reg_out_en   <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_EN   : reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_TYPE : reg_int_type <= pwdata[GPIO_WIDTH-1:0];
        ADDR_INT_POL  : reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
        default       : ; // read-only or undefined: no effect
      endcase
    end
  end

  // ---------------------------------------------------------------------------
  // APB read logic
  // ---------------------------------------------------------------------------
  always_comb begin
    read_mux = 32'h0;
    case (paddr)
      ADDR_DATA_IN   : read_mux[GPIO_WIDTH-1:0] = sync_ff2;
      ADDR_DATA_OUT  : read_mux[GPIO_WIDTH-1:0] = reg_out;
      ADDR_OUT_EN    : read_mux[GPIO_WIDTH-1:0] = reg_out_en;
      ADDR_INT_EN    : read_mux[GPIO_WIDTH-1:0] = reg_int_en;
      ADDR_INT_TYPE  : read_mux[GPIO_WIDTH-1:0] = reg_int_type;
      ADDR_INT_POL   : read_mux[GPIO_WIDTH-1:0] = reg_int_pol;
      ADDR_INT_STATE : read_mux[GPIO_WIDTH-1:0] = reg_int_state;
      default        : read_mux = 32'h0;
    endcase
  end

  // Hold the last read value after the transfer completes
  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n)
      prdata_q <= 32'h0;
    else if (apb_read)
      prdata_q <= read_mux;
  end

  assign prdata = apb_read ? read_mux : prdata_q;

  // ---------------------------------------------------------------------------
  // Interrupt logic
  // ---------------------------------------------------------------------------
  // Polarity adjust: pol = 0 -> active-high/rising, pol = 1 -> active-low/falling
  assign pol_adj_in = sync_ff2 ^ reg_int_pol;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n)
      pol_adj_in_dly <= '0;
    else
      pol_adj_in_dly <= pol_adj_in;
  end

  // Active edge (rising of polarity-adjusted signal)
  assign edge_detect = pol_adj_in & ~pol_adj_in_dly;

  // Type select: 1 = edge, 0 = level
  assign raw_int    = (reg_int_type & edge_detect) | (~reg_int_type & pol_adj_in);
  assign masked_int = raw_int & reg_int_en;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n)
      reg_int_state <= '0;
    else
      reg_int_state <= masked_int;
  end

  // ---------------------------------------------------------------------------
  // Outputs
  // ---------------------------------------------------------------------------
  assign gpio_out    = reg_out;
  assign gpio_enable = reg_out_en;
  assign gpio_int    = reg_int_state;
  assign comb_int    = |reg_int_state;

endmodule
