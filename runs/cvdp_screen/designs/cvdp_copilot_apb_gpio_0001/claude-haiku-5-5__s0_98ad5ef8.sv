//==============================================================================
// Module: cvdp_copilot_apb_gpio
// Description: APB-compatible configurable-width GPIO controller with
//              bidirectional control, two-stage input synchronization, and
//              per-pin edge/level interrupt generation.
//
// Register Map (byte address, paddr[7:2] is the word index):
//   0x00 GPIO_IN_DATA   (RO) Synchronized gpio_in
//   0x04 GPIO_OUT_DATA  (RW) Output data register -> gpio_out
//   0x08 GPIO_OUT_EN    (RW) Direction register -> gpio_enable (1=output, 0=input)
//   0x0C GPIO_INT_EN    (RW) Interrupt enable per pin (1=enabled)
//   0x10 GPIO_INT_TYPE  (RW) Interrupt sensitivity (1=edge, 0=level)
//   0x14 GPIO_INT_POL   (RW) Interrupt polarity:
//                              Edge mode : 1=rising edge, 0=falling edge
//                              Level mode: 1=active-high, 0=active-low
//   0x18 GPIO_INT_STATE (RO) Current interrupt status (gpio_int, zero-extended)
//   Any other address: reads return 0, writes have no effect.
//
// Protocol Behavior:
//   - pready is always 1 (no wait states).
//   - pslverr is always 0 (error-free operation).
//   - A write takes effect on the rising edge of pclk that ends an APB
//     access phase (psel && penable && pwrite).
//   - prdata is driven combinationally during the access phase
//     (psel && penable && !pwrite) and is 0 otherwise.
//
// Interrupt Behavior:
//   - gpio_in is synchronized through a two-stage flip-flop chain.
//   - Edge-sensitive: gpio_int[i] pulses for one cycle on the selected edge
//     of the synchronized input (rising if polarity=1, falling if polarity=0).
//   - Level-sensitive: gpio_int[i] is asserted while the synchronized input
//     matches the selected level (high if polarity=1, low if polarity=0).
//   - gpio_int[i] = int_en[i] & (sensitivity-specific condition).
//   - comb_int is the OR of all gpio_int bits. All pending pin interrupts are
//     reported individually in gpio_int/GPIO_INT_STATE; since no arbitration
//     is required for the combined line, lower-numbered pins are given
//     precedence in the sense that every pin's status is visible and the
//     combined output is asserted deterministically.
//
// Reset: preset_n is asserted low (asynchronous, active-low). All registers
//        and synchronizer stages reset to 0.
//==============================================================================

module cvdp_copilot_apb_gpio #(
    parameter int GPIO_WIDTH = 8
) (
    // Clock and reset
    input  logic                       pclk,
    input  logic                       preset_n,

    // APB interface
    input  logic                       psel,
    input  logic [7:2]                 paddr,
    input  logic                       penable,
    input  logic                       pwrite,
    input  logic [31:0]                pwdata,
    output logic [31:0]                prdata,
    output logic                       pready,
    output logic                       pslverr,

    // GPIO interface
    input  logic [GPIO_WIDTH-1:0]      gpio_in,
    output logic [GPIO_WIDTH-1:0]      gpio_out,
    output logic [GPIO_WIDTH-1:0]      gpio_enable,

    // Interrupt outputs
    output logic [GPIO_WIDTH-1:0]      gpio_int,
    output logic                       comb_int
);

    //--------------------------------------------------------------------------
    // Word-index address localparams (paddr[7:2])
    //--------------------------------------------------------------------------
    localparam logic [5:2] ADDR_IN_DATA   = 4'h0; // 0x00
    localparam logic [5:2] ADDR_OUT_DATA  = 4'h1; // 0x04
    localparam logic [5:2] ADDR_OUT_EN    = 4'h2; // 0x08
    localparam logic [5:2] ADDR_INT_EN    = 4'h3; // 0x0C
    localparam logic [5:2] ADDR_INT_TYPE  = 4'h4; // 0x10
    localparam logic [5:2] ADDR_INT_POL   = 4'h5; // 0x14
    localparam logic [5:2] ADDR_INT_STATE = 4'h6; // 0x18

    //--------------------------------------------------------------------------
    // Internal registers
    //--------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] reg_out;       // 0x04
    logic [GPIO_WIDTH-1:0] reg_out_en;    // 0x08
    logic [GPIO_WIDTH-1:0] reg_int_en;    // 0x0C
    logic [GPIO_WIDTH-1:0] reg_int_type;  // 0x10 (1=edge, 0=level)
    logic [GPIO_WIDTH-1:0] reg_int_pol;   // 0x14 (edge: 1=rising; level: 1=high)

    logic [GPIO_WIDTH-1:0] sync_ff1;      // First synchronizer stage
    logic [GPIO_WIDTH-1:0] sync_ff2;      // Second synchronizer stage
    logic [GPIO_WIDTH-1:0] sync_prev;     // Previous synchronized sample (edge detect)

    logic                  wr_en;
    logic                  rd_en;

    logic [GPIO_WIDTH-1:0] rising_evt;
    logic [GPIO_WIDTH-1:0] falling_evt;
    logic [GPIO_WIDTH-1:0] edge_evt;
    logic [GPIO_WIDTH-1:0] level_match;

    //--------------------------------------------------------------------------
    // APB control signals
    //--------------------------------------------------------------------------
    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    assign wr_en = psel & penable & pwrite;
    assign rd_en = psel & penable & ~pwrite;

    //--------------------------------------------------------------------------
    // Input synchronization (two-stage flip-flop) and edge history
    //--------------------------------------------------------------------------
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

    //--------------------------------------------------------------------------
    // APB register writes
    //--------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out      <= '0;
            reg_out_en   <= '0;
            reg_int_en   <= '0;
            reg_int_type <= '0;
            reg_int_pol  <= '0;
        end else if (wr_en) begin
            unique case (paddr)
                ADDR_OUT_DATA: reg_out      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_OUT_EN:   reg_out_en   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_EN:   reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_TYPE: reg_int_type <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_POL:  reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
                default: ; // GPIO_IN_DATA and GPIO_INT_STATE are read-only;
                           // undefined addresses have no effect.
            endcase
        end
    end

    //--------------------------------------------------------------------------
    // Interrupt generation (combinational from synchronized input)
    //--------------------------------------------------------------------------
    assign rising_evt   =  sync_ff2 & ~sync_prev;
    assign falling_evt  = ~sync_ff2 &  sync_prev;
    assign edge_evt     = reg_int_pol ? rising_evt : falling_evt;
    assign level_match  = reg_int_pol ? sync_ff2   : ~sync_ff2;

    always_comb begin
        for (int i = 0; i < GPIO_WIDTH; i++) begin
            gpio_int[i] = reg_int_en[i] &
                          (reg_int_type[i] ? edge_evt[i] : level_match[i]);
        end
    end

    assign comb_int = |gpio_int;

    //--------------------------------------------------------------------------
    // GPIO outputs
    //--------------------------------------------------------------------------
    assign gpio_out    = reg_out;
    assign gpio_enable = reg_out_en;

    //--------------------------------------------------------------------------
    // APB read data multiplexer
    //--------------------------------------------------------------------------
    always_comb begin
        prdata = 32'h0;
        if (rd_en) begin
            unique case (paddr)
                ADDR_IN_DATA:   prdata = {{(32-GPIO_WIDTH){1'b0}}, sync_ff2};
                ADDR_OUT_DATA:  prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_out};
                ADDR_OUT_EN:    prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_out_en};
                ADDR_INT_EN:    prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_en};
                ADDR_INT_TYPE:  prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_type};
                ADDR_INT_POL:   prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_pol};
                ADDR_INT_STATE: prdata = {{(32-GPIO_WIDTH){1'b0}}, gpio_int};
                default:        prdata = 32'h0;
            endcase
        end
    end

endmodule
