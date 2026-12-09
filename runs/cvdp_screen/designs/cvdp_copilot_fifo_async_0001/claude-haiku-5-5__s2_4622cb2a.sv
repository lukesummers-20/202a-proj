// ============================================================================
// Module:      fifo_async
// Description: Asynchronous (dual-clock) FIFO with configurable depth and
//              data width. Read and write pointers are Gray-coded counters
//              with one extra MSB for wrap detection. Pointers are passed
//              across clock domains through two-flop synchronizers.
//
// Notes:       DEPTH must be a power of two (and at least 2) so that the
//              Gray-coded pointers wrap correctly.
// ============================================================================
module fifo_async #(
    parameter DATA_WIDTH = 8,   // Width of the data bus
    parameter DEPTH      = 16   // Number of entries (power of two, >= 2)
)(
    // Write domain
    input  wire                   w_clk,   // Write clock
    input  wire                   w_rst,   // Write-domain reset (synchronous to w_clk)
    input  wire                   w_inc,   // Write enable
    input  wire [DATA_WIDTH-1:0]  w_data,  // Write data
    output reg                    w_full,  // FIFO full flag (write domain)

    // Read domain
    input  wire                   r_clk,   // Read clock
    input  wire                   r_rst,   // Read-domain reset (synchronous to r_clk)
    input  wire                   r_inc,   // Read enable
    output reg                    r_empty, // FIFO empty flag (read domain)
    output reg  [DATA_WIDTH-1:0]  r_data   // Read data
);

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam ADDR_WIDTH = $clog2(DEPTH);   // Memory address width
    localparam PTR_WIDTH  = ADDR_WIDTH + 1;  // Pointer width (extra wrap bit)

    // -------------------------------------------------------------------------
    // Storage
    // -------------------------------------------------------------------------
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // -------------------------------------------------------------------------
    // Pointers
    // -------------------------------------------------------------------------
    // Write domain
    reg  [PTR_WIDTH-1:0] wbin;        // Binary write pointer
    reg  [PTR_WIDTH-1:0] wgray;       // Gray write pointer
    wire [PTR_WIDTH-1:0] wbin_next;
    wire [PTR_WIDTH-1:0] wgray_next;
    wire [ADDR_WIDTH-1:0] waddr;
    wire                 wfull_val;

    // Read domain
    reg  [PTR_WIDTH-1:0] rbin;        // Binary read pointer
    reg  [PTR_WIDTH-1:0] rgray;       // Gray read pointer
    wire [PTR_WIDTH-1:0] rbin_next;
    wire [PTR_WIDTH-1:0] rgray_next;
    wire [ADDR_WIDTH-1:0] raddr;
    wire                 rempty_val;

    // Synchronizers
    // Read pointer (Gray) synchronized into write clock domain
    reg  [PTR_WIDTH-1:0] wq1_rgray, wq2_rgray;
    // Write pointer (Gray) synchronized into read clock domain
    reg  [PTR_WIDTH-1:0] rq1_wgray, rq2_wgray;

    // -------------------------------------------------------------------------
    // Address extraction
    // -------------------------------------------------------------------------
    assign waddr = wbin[ADDR_WIDTH-1:0];
    assign raddr = rbin[ADDR_WIDTH-1:0];

    // -------------------------------------------------------------------------
    // Write-side next-state logic
    // -------------------------------------------------------------------------
    assign wbin_next  = wbin + {{(PTR_WIDTH-1){1'b0}}, (w_inc & ~w_full)};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    // Full: the Gray-coded pointers match the synchronized read pointer
    // with the two MSBs inverted (the Gray-code equivalent of the binary
    // condition "MSB differs, all other bits equal").
    assign wfull_val = (wgray_next ==
                        (wq2_rgray ^ {2'b11, {(PTR_WIDTH-2){1'b0}}}));

    // -------------------------------------------------------------------------
    // Read-side next-state logic
    // -------------------------------------------------------------------------
    assign rbin_next  = rbin + {{(PTR_WIDTH-1){1'b0}}, (r_inc & ~r_empty)};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    // Empty: Gray read pointer equals the synchronized Gray write pointer
    assign rempty_val = (rgray_next == rq2_wgray);

    // -------------------------------------------------------------------------
    // Write domain: pointer registers and full flag
    // -------------------------------------------------------------------------
    always @(posedge w_clk) begin
        if (w_rst) begin
            wbin   <= {PTR_WIDTH{1'b0}};
            wgray  <= {PTR_WIDTH{1'b0}};
            w_full <= 1'b0;
        end else begin
            wbin   <= wbin_next;
            wgray  <= wgray_next;
            w_full <= wfull_val;
        end
    end

    // Memory write port (write clock domain)
    always @(posedge w_clk) begin
        if (w_inc && !w_full)
            mem[waddr] <= w_data;
    end

    // Synchronize read Gray pointer into write clock domain (2-flop)
    always @(posedge w_clk) begin
        if (w_rst) begin
            wq1_rgray <= {PTR_WIDTH{1'b0}};
            wq2_rgray <= {PTR_WIDTH{1'b0}};
        end else begin
            wq1_rgray <= rgray;
            wq2_rgray <= wq1_rgray;
        end
    end

    // -------------------------------------------------------------------------
    // Read domain: pointer registers and empty flag
    // -------------------------------------------------------------------------
    always @(posedge r_clk) begin
        if (r_rst) begin
            rbin    <= {PTR_WIDTH{1'b0}};
            rgray   <= {PTR_WIDTH{1'b0}};
            r_empty <= 1'b1;
        end else begin
            rbin    <= rbin_next;
            rgray   <= rgray_next;
            r_empty <= rempty_val;
        end
    end

    // Memory read port (read clock domain, registered output)
    always @(posedge r_clk) begin
        if (r_rst)
            r_data <= {DATA_WIDTH{1'b0}};
        else if (r_inc && !r_empty)
            r_data <= mem[raddr];
    end

    // Synchronize write Gray pointer into read clock domain (2-flop)
    always @(posedge r_clk) begin
        if (r_rst) begin
            rq1_wgray <= {PTR_WIDTH{1'b0}};
            rq2_wgray <= {PTR_WIDTH{1'b0}};
        end else begin
            rq1_wgray <= wgray;
            rq2_wgray <= rq1_wgray;
        end
    end

endmodule
