// -----------------------------------------------------------------------------
// Module      : cvdp_copilot_apb_gpio
// Description : APB-compatible GPIO peripheral with configurable width,
//               direction control, and edge/level interrupt generation.
//
// Register Map (byte offsets, decoded on paddr[7:2]):
//   0x00 : GPIO Input Data        (RO) - synchronized gpio_in
//   0x04 : GPIO Output Data       (RW) - drives gpio_out
//   0x08 : GPIO Output Enable     (RW) - drives gpio_enable (1 = output)
//   0x0C : GPIO Interrupt Enable  (RW) - 1 = interrupt enabled
//   0x10 : GPIO Interrupt Type    (RW) - 1 = edge sensitive, 0 = level
//   0x14 : GPIO Interrupt Polarity(RW) - 0 = active-high / rising edge,
//                                        1 = active-low  / falling edge
//   0x18 : GPIO Interrupt State   (RO) - current interrupt status
//
// APB: pready is always 1, pslverr is always 0. Undefined addresses read 0
// and writes to them are ignored.
// -----------------------------------------------------------------------------
module cvdp_copilot_apb_gpio #(
  parameter int GPIO_WIDTH = 8
) (
  input  logic                  pclk,
  input  logic                  preset_n,
  input  logic                  psel,
  input  logic [7:2]            paddr,
  input  logic                  penable,
  input  logic                  pwrite,
  input  logic [31:0]           pwdata,
  input  logic [GPIO_WIDTH-1:0] gpio_in,

  output logic [31:0]           prdata,
  output logic                  pready,
  output logic                  pslverr,
  output logic [GPIO_WIDTH-1:0] gpio_out,
  output logic [GPIO_WIDTH-1:0] gpio_enable,
  output logic [GPIO_WIDTH-1:0] gpio_int,
  output logic                  comb_int
);

  // ---------------------------------------------------------------------------
  // Address map (word addresses = byte offset >> 2)
  // ---------------------------------------------------------------------------
  typedef enum logic [5:0] {
    ADDR_DATA_IN   = 6'h00, // 0x00
    ADDR_DATA_OUT  = 6'h01, // 0x04
    ADDR_OUT_EN    = 6'h02, // 0x08
    ADDR_INT_EN    = 6'h03, // 0x0C
    ADDR_INT_TYPE  = 6'h04, // 0x10
    ADDR_INT_POL   = 6'h05, // 0x14
    ADDR_INT_STATE = 6'h06  // 0x18
  } reg_addr_e;

  // ---------------------------------------------------------------------------
  // Internal registers
  // ---------------------------------------------------------------------------
  logic [GPIO_WIDTH-1:0] reg_out;
  logic [GPIO_WIDTH-1:0] reg_out_en;
  logic [GPIO_WIDTH-1:0] reg_int_en;
  logic [GPIO_WIDTH-1:0] reg_int_type;
  logic [GPIO_WIDTH-1:0] reg_int_pol;
  logic [GPIO_WIDTH-1:0] reg_int_state;

  logic [GPIO_WIDTH-1:0] data_in_sync1;
  logic [GPIO_WIDTH-1:0] data_in_sync2;
  logic [GPIO_WIDTH-1:0] data_pol_adj;
  logic [GPIO_WIDTH-1:0] data_pol_adj_dly;
  logic [GPIO_WIDTH-1:0] edge_detect;
  logic [GPIO_WIDTH-1:0] raw_int;
  logic [GPIO_WIDTH-1:0] int_masked;

  logic                  write_enable;
  logic                  read_select;
  logic                  read_access;
  logic [31:0]           read_mux;
  logic [31:0]           prdata_hold;

  // ---------------------------------------------------------------------------
  // APB fixed responses
  // ---------------------------------------------------------------------------
  assign pready  = 1'b1;
  assign pslverr = 1'b0;

  // ---------------------------------------------------------------------------
  // APB control decode
  // ---------------------------------------------------------------------------
  assign write_enable = psel & penable & pwrite;   // ACCESS phase write
  assign read_select  = psel & ~pwrite;            // SETUP/ACCESS read
  assign read_access  = psel & penable & ~pwrite;  // ACCESS phase read

  // ---------------------------------------------------------------------------
  // Input synchronizer (two-stage)
  // ---------------------------------------------------------------------------
  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) begin
      data_in_sync1 <= '0;
      data_in_sync2 <= '0;
    end else begin
      data_in_sync1 <= gpio_in;
      data_in_sync2 <= data_in_sync1;
    end
  end

  // ---------------------------------------------------------------------------
  // Register writes
  // ---------------------------------------------------------------------------
  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) begin
      reg_out      <= '0;
      reg_out_en   <= '0;
      reg_int_en   <= '0;
      reg_int_type <= '0;
      reg_int_pol  <= '0;
    end else if (write_enable) begin
      case (paddr[7:2])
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
  // Interrupt logic
  //   Polarity adjust: XOR with polarity (1 = active-low / falling edge)
  //   Edge mode : rising edge of polarity-adjusted signal
  //   Level mode: polarity-adjusted level
  // All pins are evaluated in parallel, so simultaneous interrupts are all
  // captured; lower-numbered GPIOs occupy the lower bits (natural priority
  // ordering for software servicing).
  // ---------------------------------------------------------------------------
  assign data_pol_adj = data_in_sync2 ^ reg_int_pol;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) data_pol_adj_dly <= '0;
    else           data_pol_adj_dly <= data_pol_adj;
  end

  assign edge_detect = data_pol_adj & ~data_pol_adj_dly;
  assign raw_int     = (reg_int_type & edge_detect) | (~reg_int_type & data_pol_adj);
  assign int_masked  = raw_int & reg_int_en;

  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n) reg_int_state <= '0;
    else           reg_int_state <= int_masked;
  end

  // ---------------------------------------------------------------------------
  // Read mux
  // ---------------------------------------------------------------------------
  always_comb begin
    read_mux = '0;
    case (paddr[7:2])
      ADDR_DATA_IN   : read_mux[GPIO_WIDTH-1:0] = data_in_sync2;
      ADDR_DATA_OUT  : read_mux[GPIO_WIDTH-1:0] = reg_out;
      ADDR_OUT_EN    : read_mux[GPIO_WIDTH-1:0] = reg_out_en;
      ADDR_INT_EN    : read_mux[GPIO_WIDTH-1:0] = reg_int_en;
      ADDR_INT_TYPE  : read_mux[GPIO_WIDTH-1:0] = reg_int_type;
      ADDR_INT_POL   : read_mux[GPIO_WIDTH-1:0] = reg_int_pol;
      ADDR_INT_STATE : read_mux[GPIO_WIDTH-1:0] = reg_int_state;
      default        : read_mux = '0;
    endcase
  end

  // Hold the last read value after the transfer completes
  always_ff @(posedge pclk or negedge preset_n) begin
    if (!preset_n)        prdata_hold <= '0;
    else if (read_access) prdata_hold <= read_mux;
  end

  assign prdata = read_select ? read_mux : prdata_hold;

  // ---------------------------------------------------------------------------
  // Outputs
  // ---------------------------------------------------------------------------
  assign gpio_out    = reg_out;
  assign gpio_enable = reg_out_en;
  assign gpio_int    = reg_int_state;
  assign comb_int    = |reg_int_state;

endmodule
