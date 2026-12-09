// ============================================================================
// Dual-port RAM: simple dual-port memory, synchronous write on wclk,
// synchronous read on rclk (registered output)
// ============================================================================
module dual_port_RAM #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                          wclk,
    input                          wenc,
    input      [$clog2(DEPTH)-1:0] waddr,
    input      [WIDTH-1:0]         wdata,
    input                          rclk,
    input                          renc,
    input      [$clog2(DEPTH)-1:0] raddr,
    output reg [WIDTH-1:0]         rdata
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
// Pointers are (AW+1)-bit wide: AW address bits + 1 wrap bit.
// Gray-coded pointers are synchronized through 2-stage flip-flops.
// Full  : wgray_next == {~wrptr_sync[AW:AW-1], wrptr_sync[AW-2:0]}
// Empty : rgray_next == wgray_sync
// ============================================================================
module asyn_fifo #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                  wclk,
    input                  rclk,
    input                  wrstn,      // active-low write reset
    input                  rrstn,      // active-low read reset
    input                  winc,
    input                  rinc,
    input  [WIDTH-1:0]    wdata,
    output reg             wfull,
    output reg             rempty,
    output [WIDTH-1:0]    rdata
);

    localparam AW = $clog2(DEPTH);

    // ------------------------------------------------------------------
    // Pointer registers
    // ------------------------------------------------------------------
    reg  [AW:0] waddr_bin;     // binary write pointer
    reg  [AW:0] wptr;          // gray write pointer
    reg  [AW:0] wptr_buff;     // previous gray write pointer (buffer)

    reg  [AW:0] raddr_bin;     // binary read pointer
    reg  [AW:0] rptr;          // gray read pointer
    reg  [AW:0] rptr_buff;     // previous gray read pointer (buffer)

    // Next-state signals
    wire [AW:0] waddr_bin_next;
    wire [AW:0] wptr_next;
    wire [AW:0] raddr_bin_next;
    wire [AW:0] rptr_next;

    // Synchronized pointers
    reg  [AW:0] rptr_syn_q1, rptr_syn;   // read pointer synchronized to wclk
    reg  [AW:0] wptr_syn_q1, wptr_syn;   // write pointer synchronized to rclk

    // Write / read enables (gated by full / empty)
    wire wen = winc & ~wfull;
    wire ren = rinc & ~rempty;

    // ------------------------------------------------------------------
    // Write-side pointer and Gray code generation
    // ------------------------------------------------------------------
    assign waddr_bin_next = waddr_bin + {{AW{1'b0}}, wen};
    assign wptr_next      = (waddr_bin_next >> 1) ^ waddr_bin_next;

    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            waddr_bin <= {(AW+1){1'b0}};
            wptr      <= {(AW+1){1'b0}};
            wptr_buff <= {(AW+1){1'b0}};
        end else begin
            waddr_bin <= waddr_bin_next;
            wptr      <= wptr_next;
            wptr_buff <= wptr;
        end
    end

    // ------------------------------------------------------------------
    // Read-side pointer and Gray code generation
    // ------------------------------------------------------------------
    assign raddr_bin_next = raddr_bin + {{AW{1'b0}}, ren};
    assign rptr_next      = (raddr_bin_next >> 1) ^ raddr_bin_next;

    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            raddr_bin <= {(AW+1){1'b0}};
            rptr      <= {(AW+1){1'b0}};
            rptr_buff <= {(AW+1){1'b0}};
        end else begin
            raddr_bin <= raddr_bin_next;
            rptr      <= rptr_next;
            rptr_buff <= rptr;
        end
    end

    // ------------------------------------------------------------------
    // Read pointer synchronizer (rclk -> wclk), two-stage
    // ------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            rptr_syn_q1 <= {(AW+1){1'b0}};
            rptr_syn    <= {(AW+1){1'b0}};
        end else begin
            rptr_syn_q1 <= rptr;
            rptr_syn    <= rptr_syn_q1;
        end
    end

    // ------------------------------------------------------------------
    // Write pointer synchronizer (wclk -> rclk), two-stage
    // ------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            wptr_syn_q1 <= {(AW+1){1'b0}};
            wptr_syn    <= {(AW+1){1'b0}};
        end else begin
            wptr_syn_q1 <= wptr;
            wptr_syn    <= wptr_syn_q1;
        end
    end

    // ------------------------------------------------------------------
    // Full flag (write domain)
    // FIFO is full when the next write pointer equals the synchronized
    // read pointer with its two MSBs inverted and remaining bits equal.
    // ------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn)
            wfull <= 1'b0;
        else
            wfull <= (wptr_next == {~rptr_syn[AW:AW-1], rptr_syn[AW-2:0]});
    end

    // ------------------------------------------------------------------
    // Empty flag (read domain)
    // FIFO is empty when the next read pointer equals the synchronized
    // write pointer.
    // ------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn)
            rempty <= 1'b1;
        else
            rempty <= (rptr_next == wptr_syn);
    end

    // ------------------------------------------------------------------
    // Dual-port RAM instance
    // Address uses the lower AW bits of the binary pointers.
    // ------------------------------------------------------------------
    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk (wclk),
        .wenc (wen),
        .waddr(waddr_bin[AW-1:0]),
        .wdata(wdata),
        .rclk (rclk),
        .renc (ren),
        .raddr(raddr_bin[AW-1:0]),
        .rdata(rdata)
    );

endmodule
