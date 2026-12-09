//------------------------------------------------------------------------------
// Module      : cvdp_copilot_apb_gpio
// Description : APB-compatible GPIO peripheral with configurable width,
//               direction control, and edge/level interrupt generation.
//
// Register Map (byte offsets, paddr[7:2] = word index):
//   0x00 : GPIO Input Data         (RO) - synchronized gpio_in
//   0x04 : GPIO Output Data        (RW) - drives gpio_out
//   0x08 : GPIO Output Enable      (RW) - drives gpio_enable (1=output, 0=input)
//   0x0C : GPIO Interrupt Enable   (RW) - 1 = interrupt enabled
//   0x10 : GPIO Interrupt Type     (RW) - 1 = edge-sensitive, 0 = level-sensitive
//   0x14 : GPIO Interrupt Polarity (RW) - 1 = active-high / rising edge,
//                                         0 = active-low  / falling edge
//   0x18 : GPIO Interrupt State    (RO) - current interrupt status (gpio_int)
//
// Notes:
//   * pready is always high (no wait states); pslverr is always low.
//   * Undefined addresses read as 0; writes to them have no effect.
//   * Each GPIO has an independent interrupt line, so simultaneous interrupts
//     are all reported concurrently; software servicing comb_int should scan
//     the Interrupt State register from bit 0 upward (lower index = higher
//     priority).
//------------------------------------------------------------------------------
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

    //--------------------------------------------------------------------------
    // Address decode
    //--------------------------------------------------------------------------
    typedef enum logic [5:0] {
        ADDR_DATA_IN  = 6'h00,  // 0x00
        ADDR_DATA_OUT = 6'h01,  // 0x04
        ADDR_OUT_EN   = 6'h02,  // 0x08
        ADDR_INT_EN   = 6'h03,  // 0x0C
        ADDR_INT_TYPE = 6'h04,  // 0x10
        ADDR_INT_POL  = 6'h05,  // 0x14
        ADDR_INT_STATE= 6'h06   // 0x18
    } gpio_addr_e;

    //--------------------------------------------------------------------------
    // Internal registers
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] data_in_sync1;
    logic [GPIO_WIDTH-1:0] data_in_sync2;
    logic [GPIO_WIDTH-1:0] data_in_last;

    logic [GPIO_WIDTH-1:0] reg_out;
    logic [GPIO_WIDTH-1:0] reg_dir;
    logic [GPIO_WIDTH-1:0] reg_int_en;
    logic [GPIO_WIDTH-1:0] reg_int_type;
    logic [GPIO_WIDTH-1:0] reg_int_pol;
    logic [GPIO_WIDTH-1:0] reg_int_state;

    //--------------------------------------------------------------------------
    // APB control
    //--------------------------------------------------------------------------
    logic write_en;
    logic read_en;

    assign write_en = psel & penable & pwrite;
    assign read_en  = psel & ~pwrite;

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    //--------------------------------------------------------------------------
    // Two-stage synchronizer for gpio_in (+ history for edge detection)
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            data_in_sync1 <= '0;
            data_in_sync2 <= '0;
            data_in_last  <= '0;
        end else begin
            data_in_sync1 <= gpio_in;
            data_in_sync2 <= data_in_sync1;
            data_in_last  <= data_in_sync2;
        end
    end

    //--------------------------------------------------------------------------
    // Register writes
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out      <= '0;
            reg_dir      <= '0;
            reg_int_en   <= '0;
            reg_int_type <= '0;
            reg_int_pol  <= '0;
        end else if (write_en) begin
            case (paddr)
                ADDR_DATA_OUT: reg_out      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_OUT_EN:   reg_dir      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_EN:   reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_TYPE: reg_int_type <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_POL:  reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
                default: ;  // RO or undefined: no effect
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Interrupt logic
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] rise_edge;
    logic [GPIO_WIDTH-1:0] fall_edge;
    logic [GPIO_WIDTH-1:0] edge_int;
    logic [GPIO_WIDTH-1:0] level_int;
    logic [GPIO_WIDTH-1:0] raw_int;

    assign rise_edge = data_in_sync2 & ~data_in_last;
    assign fall_edge = ~data_in_sync2 & data_in_last;

    // Polarity: 1 -> rising edge / high level, 0 -> falling edge / low level
    assign edge_int  = (rise_edge & reg_int_pol) | (fall_edge & ~reg_int_pol);
    assign level_int = (data_in_sync2 & reg_int_pol) | (~data_in_sync2 & ~reg_int_pol);

    // Type: 1 -> edge-sensitive, 0 -> level-sensitive
    assign raw_int = (edge_int & reg_int_type) | (level_int & ~reg_int_type);

    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_int_state <= '0;
        end else begin
            reg_int_state <= raw_int & reg_int_en;
        end
    end

    //--------------------------------------------------------------------------
    // Read data path (registered, held between transfers)
    //--------------------------------------------------------------------------
    logic [31:0] read_mux;

    always_comb begin
        read_mux = 32'h0;
        case (paddr)
            ADDR_DATA_IN:   read_mux[GPIO_WIDTH-1:0] = data_in_sync2;
            ADDR_DATA_OUT:  read_mux[GPIO_WIDTH-1:0] = reg_out;
            ADDR_OUT_EN:    read_mux[GPIO_WIDTH-1:0] = reg_dir;
            ADDR_INT_EN:    read_mux[GPIO_WIDTH-1:0] = reg_int_en;
            ADDR_INT_TYPE:  read_mux[GPIO_WIDTH-1:0] = reg_int_type;
            ADDR_INT_POL:   read_mux[GPIO_WIDTH-1:0] = reg_int_pol;
            ADDR_INT_STATE: read_mux[GPIO_WIDTH-1:0] = reg_int_state;
            default:        read_mux = 32'h0;
        endcase
    end

    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            prdata <= 32'h0;
        end else if (read_en) begin
            prdata <= read_mux;
        end
    end

    //--------------------------------------------------------------------------
    // Outputs
    //--------------------------------------------------------------------------
    assign gpio_out    = reg_out;
    assign gpio_enable = reg_dir;
    assign gpio_int    = reg_int_state;
    assign comb_int    = |reg_int_state;

endmodule
