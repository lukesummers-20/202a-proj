//------------------------------------------------------------------------------
// Module      : cvdp_copilot_apb_gpio
// Description : APB-compatible GPIO peripheral with configurable width,
//               bidirectional direction control, edge/level interrupt
//               generation with polarity control, and two-stage input
//               synchronization.
//
// Register Map (byte address):
//   0x00 : GPIO Input Data        (RO) - synchronized gpio_in
//   0x04 : GPIO Output Data       (RW) - drives gpio_out
//   0x08 : GPIO Output Enable     (RW) - drives gpio_enable (1=output)
//   0x0C : GPIO Interrupt Enable  (RW) - per-bit interrupt enable
//   0x10 : GPIO Interrupt Type    (RW) - 1 = edge, 0 = level
//   0x14 : GPIO Interrupt Polarity(RW) - 1 = active-high/rising,
//                                        0 = active-low/falling
//   0x18 : GPIO Interrupt State   (RO) - current interrupt status
//
// Notes:
//   * pready is always 1, pslverr is always 0.
//   * Undefined addresses read as 0; writes to them have no effect.
//   * Supports GPIO_WIDTH from 1 to 32.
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
    // Register address decode (word addresses = byte address >> 2)
    //--------------------------------------------------------------------------
    typedef enum logic [5:0] {
        ADDR_DATA_IN   = 6'h00, // 0x00
        ADDR_DATA_OUT  = 6'h01, // 0x04
        ADDR_OUT_EN    = 6'h02, // 0x08
        ADDR_INT_EN    = 6'h03, // 0x0C
        ADDR_INT_TYPE  = 6'h04, // 0x10
        ADDR_INT_POL   = 6'h05, // 0x14
        ADDR_INT_STATE = 6'h06  // 0x18
    } gpio_addr_e;

    //--------------------------------------------------------------------------
    // Internal registers
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] reg_out;
    logic [GPIO_WIDTH-1:0] reg_dir;
    logic [GPIO_WIDTH-1:0] reg_int_en;
    logic [GPIO_WIDTH-1:0] reg_int_type;
    logic [GPIO_WIDTH-1:0] reg_int_pol;
    logic [GPIO_WIDTH-1:0] reg_int_state;

    logic [GPIO_WIDTH-1:0] gpio_sync1;
    logic [GPIO_WIDTH-1:0] gpio_sync2;
    logic [GPIO_WIDTH-1:0] gpio_prev;

    //--------------------------------------------------------------------------
    // APB control
    //--------------------------------------------------------------------------
    logic write_enable;
    logic read_enable;

    assign write_enable = psel & penable & pwrite;   // ACCESS phase write
    assign read_enable  = psel & ~pwrite;            // SETUP/ACCESS phase read

    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    //--------------------------------------------------------------------------
    // Zero-extend helper
    //--------------------------------------------------------------------------
    function automatic logic [31:0] zext(input logic [GPIO_WIDTH-1:0] v);
        logic [31:0] r;
        r = '0;
        r[GPIO_WIDTH-1:0] = v;
        return r;
    endfunction

    //--------------------------------------------------------------------------
    // Two-stage input synchronizer + previous-value register for edge detect
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            gpio_sync1 <= '0;
            gpio_sync2 <= '0;
            gpio_prev  <= '0;
        end else begin
            gpio_sync1 <= gpio_in;
            gpio_sync2 <= gpio_sync1;
            gpio_prev  <= gpio_sync2;
        end
    end

    //--------------------------------------------------------------------------
    // Register write logic
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out      <= '0;
            reg_dir      <= '0;
            reg_int_en   <= '0;
            reg_int_type <= '0;
            reg_int_pol  <= '0;
        end else if (write_enable) begin
            case (paddr[7:2])
                ADDR_DATA_OUT: reg_out      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_OUT_EN:   reg_dir      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_EN:   reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_TYPE: reg_int_type <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_POL:  reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
                default: ; // read-only or undefined: no effect
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Register read logic (registered, held between transfers)
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            prdata <= '0;
        end else if (read_enable) begin
            case (paddr[7:2])
                ADDR_DATA_IN:   prdata <= zext(gpio_sync2);
                ADDR_DATA_OUT:  prdata <= zext(reg_out);
                ADDR_OUT_EN:    prdata <= zext(reg_dir);
                ADDR_INT_EN:    prdata <= zext(reg_int_en);
                ADDR_INT_TYPE:  prdata <= zext(reg_int_type);
                ADDR_INT_POL:   prdata <= zext(reg_int_pol);
                ADDR_INT_STATE: prdata <= zext(reg_int_state);
                default:        prdata <= '0;
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Interrupt logic (bitwise; all bits evaluated in parallel)
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] rise_edge;
    logic [GPIO_WIDTH-1:0] fall_edge;
    logic [GPIO_WIDTH-1:0] edge_detect;
    logic [GPIO_WIDTH-1:0] level_detect;
    logic [GPIO_WIDTH-1:0] int_raw;

    assign rise_edge    =  gpio_sync2 & ~gpio_prev;
    assign fall_edge    = ~gpio_sync2 &  gpio_prev;
    assign edge_detect  = (rise_edge & reg_int_pol) | (fall_edge & ~reg_int_pol);
    assign level_detect = (gpio_sync2 & reg_int_pol) | (~gpio_sync2 & ~reg_int_pol);
    assign int_raw      = ((edge_detect & reg_int_type) | (level_detect & ~reg_int_type))
                          & reg_int_en;

    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_int_state <= '0;
        end else begin
            reg_int_state <= int_raw;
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
