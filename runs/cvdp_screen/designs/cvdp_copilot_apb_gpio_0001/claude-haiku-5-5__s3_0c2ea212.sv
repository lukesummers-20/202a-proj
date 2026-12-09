//============================================================================
// Module: cvdp_copilot_apb_gpio
// Description: Parameterized APB GPIO controller with per-pin direction
//              control, two-stage input synchronization, and per-pin
//              edge/level interrupt generation with polarity control.
//
// Register map (byte offsets, word aligned, paddr[7:2] used for decode):
//   0x00  GPIO Input Data        (RO) synchronized gpio_in
//   0x04  GPIO Output Data       (RW) drives gpio_out
//   0x08  GPIO Output Enable     (RW) 1 = output, 0 = input
//   0x0C  GPIO Interrupt Enable  (RW) 1 = interrupt enabled for pin
//   0x10  GPIO Interrupt Type    (RW) 0 = edge-sensitive, 1 = level-sensitive
//   0x14  GPIO Interrupt Polarity(RW) 1 = active-high / rising edge,
//                                     0 = active-low  / falling edge
//   0x18  GPIO Interrupt State   (RO) current per-pin interrupt status
//   Any other address: reads return 0, writes have no effect.
//
// Interrupt semantics:
//   Edge mode  (type=0): pol=1 -> interrupt on rising edge of synchronized
//                        input; pol=0 -> interrupt on falling edge.
//   Level mode (type=1): pol=1 -> interrupt while input is high;
//                        pol=0 -> interrupt while input is low.
//   gpio_int[i] = int_en[i] & condition[i]  (combinational from registered
//                 state, so no additional latency beyond the synchronizer).
//   comb_int    = |gpio_int. All pins are reported individually in the
//                 interrupt state register, so simultaneous interrupts are
//                 never lost; lower-numbered pins have priority in the sense
//                 that they are always visible and reported first in the
//                 bit-ordered state register.
//
// Protocol assumptions: pready is always 1, pslverr is always 0.
// Register writes occur in the APB ACCESS phase (psel & penable & pwrite).
// Reads are combinational in the cycle psel is asserted with pwrite low.
// Reset: asynchronous, active-low (preset_n); all registers reset to 0.
//============================================================================

module cvdp_copilot_apb_gpio #(
    parameter int GPIO_WIDTH = 8
) (
    // Clock and reset
    input  logic                     pclk,
    input  logic                     preset_n,

    // APB slave interface
    input  logic                     psel,
    input  logic [7:2]               paddr,
    input  logic                     penable,
    input  logic                     pwrite,
    input  logic [31:0]              pwdata,
    output logic [31:0]              prdata,
    output logic                     pready,
    output logic                     pslverr,

    // GPIO interface
    input  logic [GPIO_WIDTH-1:0]    gpio_in,
    output logic [GPIO_WIDTH-1:0]    gpio_out,
    output logic [GPIO_WIDTH-1:0]    gpio_enable,
    output logic [GPIO_WIDTH-1:0]    gpio_int,
    output logic                     comb_int
);

    //------------------------------------------------------------------------
    // Address map (paddr[7:2] word index)
    //------------------------------------------------------------------------
    localparam logic [7:2] ADDR_IN_DATA  = 6'h00; // 0x00
    localparam logic [7:2] ADDR_OUT_DATA = 6'h01; // 0x04
    localparam logic [7:2] ADDR_OE       = 6'h02; // 0x08
    localparam logic [7:2] ADDR_INT_EN   = 6'h03; // 0x0C
    localparam logic [7:2] ADDR_INT_TYPE = 6'h04; // 0x10
    localparam logic [7:2] ADDR_INT_POL  = 6'h05; // 0x14
    localparam logic [7:2] ADDR_INT_STAT = 6'h06; // 0x18

    //------------------------------------------------------------------------
    // Internal registers
    //------------------------------------------------------------------------
    logic [GPIO_WIDTH-1:0] sync_meta;     // first synchronizer stage
    logic [GPIO_WIDTH-1:0] sync_q;        // second synchronizer stage
    logic [GPIO_WIDTH-1:0] sync_prev;     // previous synchronized sample
    logic [GPIO_WIDTH-1:0] reg_out;       // output data register
    logic [GPIO_WIDTH-1:0] reg_oe;        // output enable register
    logic [GPIO_WIDTH-1:0] reg_int_en;    // interrupt enable register
    logic [GPIO_WIDTH-1:0] reg_int_type;  // interrupt type register
    logic [GPIO_WIDTH-1:0] reg_int_pol;   // interrupt polarity register

    logic                  wr_en;
    logic [GPIO_WIDTH-1:0] edge_rise;
    logic [GPIO_WIDTH-1:0] edge_fall;
    logic [GPIO_WIDTH-1:0] edge_hit;
    logic [GPIO_WIDTH-1:0] level_hit;
    logic [GPIO_WIDTH-1:0] int_cond;
    logic [GPIO_WIDTH-1:0] int_state;

    //------------------------------------------------------------------------
    // Constant APB responses
    //------------------------------------------------------------------------
    assign pready  = 1'b1;
    assign pslverr = 1'b0;

    //------------------------------------------------------------------------
    // Write strobe: valid during ACCESS phase for write transfers
    //------------------------------------------------------------------------
    assign wr_en = psel & penable & pwrite;

    //------------------------------------------------------------------------
    // Input synchronization (two-stage flip-flop) and edge history
    //------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            sync_meta <= '0;
            sync_q    <= '0;
            sync_prev <= '0;
        end else begin
            sync_meta <= gpio_in;
            sync_q    <= sync_meta;
            sync_prev <= sync_q;
        end
    end

    //------------------------------------------------------------------------
    // Register write logic
    //------------------------------------------------------------------------
    always_ff @(posedge pclk or negedge preset_n) begin
        if (!preset_n) begin
            reg_out      <= '0;
            reg_oe       <= '0;
            reg_int_en   <= '0;
            reg_int_type <= '0;
            reg_int_pol  <= '0;
        end else if (wr_en) begin
            case (paddr)
                ADDR_OUT_DATA: reg_out      <= pwdata[GPIO_WIDTH-1:0];
                ADDR_OE:       reg_oe       <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_EN:   reg_int_en   <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_TYPE: reg_int_type <= pwdata[GPIO_WIDTH-1:0];
                ADDR_INT_POL:  reg_int_pol  <= pwdata[GPIO_WIDTH-1:0];
                default: ; // read-only or undefined addresses: no effect
            endcase
        end
    end

    //------------------------------------------------------------------------
    // GPIO outputs
    //------------------------------------------------------------------------
    assign gpio_out    = reg_out;
    assign gpio_enable = reg_oe;

    //------------------------------------------------------------------------
    // Interrupt logic
    //------------------------------------------------------------------------
    assign edge_rise = sync_q & ~sync_prev;
    assign edge_fall = ~sync_q & sync_prev;

    // Edge mode: polarity selects rising (1) or falling (0) edge
    assign edge_hit  = (reg_int_pol & edge_rise) | (~reg_int_pol & edge_fall);

    // Level mode: polarity selects active-high (1) or active-low (0) level
    assign level_hit = (reg_int_pol & sync_q) | (~reg_int_pol & ~sync_q);

    // Type selects between edge (0) and level (1) sensitivity
    assign int_cond  = (reg_int_type & level_hit) | (~reg_int_type & edge_hit);

    assign gpio_int  = reg_int_en & int_cond;
    assign comb_int  = |gpio_int;

    // Interrupt state register reflects current per-pin interrupt status
    assign int_state = gpio_int;

    //------------------------------------------------------------------------
    // Register read logic (combinational, zero for undefined addresses)
    //------------------------------------------------------------------------
    always_comb begin
        prdata = 32'h0;
        if (psel && !pwrite) begin
            case (paddr)
                ADDR_IN_DATA:  prdata = {{(32-GPIO_WIDTH){1'b0}}, sync_q};
                ADDR_OUT_DATA: prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_out};
                ADDR_OE:       prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_oe};
                ADDR_INT_EN:   prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_en};
                ADDR_INT_TYPE: prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_type};
                ADDR_INT_POL:  prdata = {{(32-GPIO_WIDTH){1'b0}}, reg_int_pol};
                ADDR_INT_STAT: prdata = {{(32-GPIO_WIDTH){1'b0}}, int_state};
                default:       prdata = 32'h0;
            endcase
        end
    end

endmodule
