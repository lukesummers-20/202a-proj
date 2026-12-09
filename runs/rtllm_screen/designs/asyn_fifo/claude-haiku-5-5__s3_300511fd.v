// ============================================================================
// Dual-port RAM: separate write and read clocks, synchronous write,
// synchronous (registered) read.
// ============================================================================
module dual_port_RAM #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                         wclk,
    input                         wenc,
    input  [$clog2(DEPTH)-1:0]    waddr,
    input  [WIDTH-1:0]            wdata,
    input                         rclk,
    input                         renc,
    input  [$clog2(DEPTH)-1:0]    raddr,
    output reg [WIDTH-1:0]        rdata
);

    reg [WIDTH-1:0] RAM_MEM [0:DEPTH-1];

    always @(posedge wclk) begin
        if (wenc)
            RAM_MEM[waddr] <= wdata;
    end

    always @(posedge rclk) begin
        if (renc)
            rdata <= RAM_MEM[raddr];
    end

endmodule

// ============================================================================
// Asynchronous FIFO
//   - Read/write pointers are kept in binary and Gray code (ADDR_W+1 bits).
//   - Pointer Gray codes are synchronized into the other clock domain with
//     two-stage flip-flop synchronizers.
//   - Empty: read Gray pointer equals synchronized write Gray pointer.
//   - Full : write Gray pointer equals synchronized read Gray pointer with
//            the two MSBs inverted and the remaining bits unchanged.
// ============================================================================
module asyn_fifo #(
    parameter WIDTH = 8,
    parameter DEPTH = 16
)(
    input                    wclk,
    input                    rclk,
    input                    wrstn,     // active-low write reset
    input                    rrstn,     // active-low read reset
    input                    winc,
    input                    rinc,
    input  [WIDTH-1:0]       wdata,
    output                   wfull,
    output                   rempty,
    output [WIDTH-1:0]       rdata
);

    localparam ADDR_W = $clog2(DEPTH);
    localparam PTR_W  = ADDR_W + 1;

    // ------------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------------
    reg  [PTR_W-1:0] wbin;          // write pointer (binary)
    reg  [PTR_W-1:0] wptr;          // write pointer (Gray)
    reg  [PTR_W-1:0] rbin;          // read pointer (binary)
    reg  [PTR_W-1:0] rptr;          // read pointer (Gray)

    reg  [PTR_W-1:0] rptr_syn1;     // read pointer synchronizer (wclk domain)
    reg  [PTR_W-1:0] rptr_syn;
    reg  [PTR_W-1:0] wptr_syn1;     // write pointer synchronizer (rclk domain)
    reg  [PTR_W-1:0] wptr_syn;

    reg              wfull_r;
    reg              rempty_r;

    wire [PTR_W-1:0] wbin_next;
    wire [PTR_W-1:0] wptr_next;
    wire [PTR_W-1:0] rbin_next;
    wire [PTR_W-1:0] rptr_next;

    wire wen;
    wire ren;

    // Enables gated by full/empty status
    assign wen = winc & ~wfull_r;
    assign ren = rinc & ~rempty_r;

    // Binary increment and Gray conversion
    assign wbin_next = wbin + {{(PTR_W-1){1'b0}}, wen};
    assign wptr_next = (wbin_next >> 1) ^ wbin_next;

    assign rbin_next = rbin + {{(PTR_W-1){1'b0}}, ren};
    assign rptr_next = (rbin_next >> 1) ^ rbin_next;

    // ------------------------------------------------------------------------
    // Write data controller (wclk domain)
    // ------------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            wbin    <= {PTR_W{1'b0}};
            wptr    <= {PTR_W{1'b0}};
            wfull_r <= 1'b0;
        end else begin
            wbin    <= wbin_next;
            wptr    <= wptr_next;
            // Full when next write Gray pointer equals the synchronized read
            // Gray pointer with its two MSBs inverted.
            wfull_r <= (wptr_next == {~rptr_syn[PTR_W-1:PTR_W-2], rptr_syn[PTR_W-3:0]});
        end
    end

    // ------------------------------------------------------------------------
    // Read data controller (rclk domain)
    // ------------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            rbin     <= {PTR_W{1'b0}};
            rptr     <= {PTR_W{1'b0}};
            rempty_r <= 1'b1;
        end else begin
            rbin     <= rbin_next;
            rptr     <= rptr_next;
            // Empty when next read Gray pointer equals synchronized write pointer
            rempty_r <= (rptr_next == wptr_syn);
        end
    end

    // ------------------------------------------------------------------------
    // Read pointer synchronizer: rptr -> wclk domain (two-stage)
    // ------------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            rptr_syn1 <= {PTR_W{1'b0}};
            rptr_syn  <= {PTR_W{1'b0}};
        end else begin
            rptr_syn1 <= rptr;
            rptr_syn  <= rptr_syn1;
        end
    end

    // ------------------------------------------------------------------------
    // Write pointer synchronizer: wptr -> rclk domain (two-stage)
    // ------------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            wptr_syn1 <= {PTR_W{1'b0}};
            wptr_syn  <= {PTR_W{1'b0}};
        end else begin
            wptr_syn1 <= wptr;
            wptr_syn  <= wptr_syn1;
        end
    end

    // ------------------------------------------------------------------------
    // Dual-port RAM
    // ------------------------------------------------------------------------
    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (wen),
        .waddr (wbin[ADDR_W-1:0]),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (ren),
        .raddr (rbin[ADDR_W-1:0]),
        .rdata (rdata)
    );

    // ------------------------------------------------------------------------
    // Status outputs
    // ------------------------------------------------------------------------
    assign wfull  = wfull_r;
    assign rempty = rempty_r;

endmodule
