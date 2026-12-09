// ============================================================================
// Module: wishbone_to_ahb_bridge
// Description: Translates Wishbone classic single-cycle transfers into AHB-Lite
//              single transfers (HBURST = SINGLE). Byte, halfword and word
//              accesses are selected from sel_i. Address and size are derived
//              from sel_i, and transfers are serialized through a small FSM
//              (IDLE -> ADDR -> DATA) that honours hready wait states.
//
//              Note: clk_i (Wishbone side) and hclk (AHB side) are treated as
//              the same synchronous clock domain. The FSM and all registers are
//              clocked on hclk.
// ============================================================================
module wishbone_to_ahb_bridge (
    // Wishbone slave-side interface (from WB master)
    input  wire        clk_i,
    input  wire        rst_i,      // active-low reset
    input  wire        cyc_i,
    input  wire        stb_i,
    input  wire [3:0]  sel_i,
    input  wire        we_i,
    input  wire [31:0] addr_i,
    input  wire [31:0] data_i,
    output reg  [31:0] data_o,
    output reg         ack_o,

    // AHB master-side interface (to AHB slave)
    input  wire        hclk,
    input  wire        hreset_n,   // active-low reset
    input  wire [31:0] hrdata,
    input  wire [1:0]  hresp,
    input  wire        hready,
    output reg  [1:0]  htrans,
    output reg  [2:0]  hsize,
    output wire [2:0]  hburst,
    output reg         hwrite,
    output reg  [31:0] haddr,
    output reg  [31:0] hwdata
);

    // -----------------------------------------------------------------------
    // Constants
    // -----------------------------------------------------------------------
    localparam [1:0] HTRANS_IDLE   = 2'b00;
    localparam [1:0] HTRANS_NONSEQ = 2'b10;

    localparam [2:0] HSIZE_BYTE    = 3'b000;
    localparam [2:0] HSIZE_HALF    = 3'b001;
    localparam [2:0] HSIZE_WORD    = 3'b010;

    localparam [1:0] ST_IDLE = 2'd0;
    localparam [1:0] ST_ADDR = 2'd1;
    localparam [1:0] ST_DATA = 2'd2;

    // Only SINGLE bursts are issued
    assign hburst = 3'b000;

    // -----------------------------------------------------------------------
    // Internal state
    // -----------------------------------------------------------------------
    reg [1:0] state;
    reg [3:0] sel_r;       // latched byte enables of the current transfer

    // -----------------------------------------------------------------------
    // sel_i decoding: determines validity, AHB size and byte-lane offset.
    // Only naturally contiguous, lane-aligned patterns are accepted:
    //   0001/0010/0100/1000 -> byte at lane 0/1/2/3
    //   0011 / 1100         -> halfword at lane 0 / lane 2
    //   1111                -> word
    // Any other pattern (0000, non-contiguous, misaligned) is rejected and is
    // acknowledged without issuing an AHB transfer, so no data is corrupted.
    // -----------------------------------------------------------------------
    reg        sel_valid;
    reg [2:0]  sel_size;
    reg [1:0]  sel_offset;

    always @(*) begin
        sel_valid  = 1'b0;
        sel_size   = HSIZE_WORD;
        sel_offset = 2'b00;
        case (sel_i)
            4'b0001: begin sel_valid = 1'b1; sel_size = HSIZE_BYTE; sel_offset = 2'd0; end
            4'b0010: begin sel_valid = 1'b1; sel_size = HSIZE_BYTE; sel_offset = 2'd1; end
            4'b0100: begin sel_valid = 1'b1; sel_size = HSIZE_BYTE; sel_offset = 2'd2; end
            4'b1000: begin sel_valid = 1'b1; sel_size = HSIZE_BYTE; sel_offset = 2'd3; end
            4'b0011: begin sel_valid = 1'b1; sel_size = HSIZE_HALF; sel_offset = 2'd0; end
            4'b1100: begin sel_valid = 1'b1; sel_size = HSIZE_HALF; sel_offset = 2'd2; end
            4'b1111: begin sel_valid = 1'b1; sel_size = HSIZE_WORD; sel_offset = 2'd0; end
            default: begin sel_valid = 1'b0; sel_size = HSIZE_WORD; sel_offset = 2'd0; end
        endcase
    end

    // Expand byte enables into a 32-bit lane mask
    function automatic [31:0] lane_mask(input [3:0] s);
        lane_mask = {{8{s[3]}}, {8{s[2]}}, {8{s[1]}}, {8{s[0]}}};
    endfunction

    // -----------------------------------------------------------------------
    // Wishbone/AHB request handling and FSM
    //   - Wishbone and AHB data are both little-endian, so byte lanes map
    //     directly: lane n of one bus is lane n of the other. The lane offset
    //     of the access is derived from sel_i and folded into HADDR.
    //   - Write data is captured with the address and held for the data phase.
    //   - Read data is returned with unselected lanes masked to zero.
    //   - ack_o is registered and asserted only after the AHB data phase has
    //     completed (hready high).
    // -----------------------------------------------------------------------
    always @(posedge hclk) begin
        if (!rst_i || !hreset_n) begin
            state    <= ST_IDLE;
            sel_r    <= 4'b0000;
            ack_o    <= 1'b0;
            data_o   <= 32'd0;
            htrans   <= HTRANS_IDLE;
            hsize    <= HSIZE_WORD;
            hwrite   <= 1'b0;
            haddr    <= 32'd0;
            hwdata   <= 32'd0;
        end else begin
            // ack_o is a single-cycle pulse by default
            ack_o <= 1'b0;

            case (state)
                // ---------------------------------------------------------
                // IDLE: wait for a new Wishbone request. The !ack_o check
                // prevents re-accepting the request that was just completed.
                // ---------------------------------------------------------
                ST_IDLE: begin
                    htrans <= HTRANS_IDLE;
                    if (cyc_i && stb_i && !ack_o) begin
                        if (sel_valid) begin
                            // Address phase: aligned address with lane offset
                            haddr  <= {addr_i[31:2], 2'b00} | {30'd0, sel_offset};
                            hsize  <= sel_size;
                            hwrite <= we_i;
                            htrans <= HTRANS_NONSEQ;
                            // Hold write data for the subsequent data phase
                            hwdata <= data_i;
                            sel_r  <= sel_i;
                            state  <= ST_ADDR;
                        end else begin
                            // Invalid byte selection: acknowledge without
                            // touching the AHB bus or the slave.
                            data_o <= 32'd0;
                            ack_o  <= 1'b1;
                        end
                    end
                end

                // ---------------------------------------------------------
                // ADDR: NONSEQ address is on the bus; wait until the slave
                // accepts it (hready high). Then the data phase follows.
                // ---------------------------------------------------------
                ST_ADDR: begin
                    if (hready) begin
                        htrans <= HTRANS_IDLE;
                        state  <= ST_DATA;
                    end
                end

                // ---------------------------------------------------------
                // DATA: wait for the data phase to complete (hready high),
                // then return read data / acknowledge the Wishbone master.
                // ---------------------------------------------------------
                ST_DATA: begin
                    if (hready) begin
                        if (hwrite)
                            data_o <= 32'd0;
                        else
                            data_o <= hrdata & lane_mask(sel_r);
                        ack_o <= 1'b1;
                        state <= ST_IDLE;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                end
            endcase
        end
    end

endmodule
