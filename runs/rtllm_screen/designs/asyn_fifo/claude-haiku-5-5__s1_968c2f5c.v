// ============================================================
// Dual-port RAM (storage) submodule
// ============================================================
module dual_port_RAM #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                          wclk,
    input                          wenc,
    input  [$clog2(DEPTH)-1:0]     waddr,
    input  [WIDTH-1:0]             wdata,
    input                          rclk,
    input                          renc,
    input  [$clog2(DEPTH)-1:0]     raddr,
    output reg [WIDTH-1:0]         rdata
);

    reg [WIDTH-1:0] RAM_MEM [0:DEPTH-1];

    // Write port (synchronous to wclk)
    always @(posedge wclk) begin
        if (wenc)
            RAM_MEM[waddr] <= wdata;
    end

    // Read port (synchronous to rclk)
    always @(posedge rclk) begin
        if (renc)
            rdata <= RAM_MEM[raddr];
    end

endmodule


// ============================================================
// Asynchronous FIFO top module
// ============================================================
module asyn_fifo #(
    parameter WIDTH = 8,
    parameter DEPTH = 16
)(
    input                  wclk,
    input                  rclk,
    input                  wrstn,      // active-low write reset
    input                  rrstn,      // active-low read reset
    input                  winc,
    input                  rinc,
    input  [WIDTH-1:0]     wdata,
    output reg             wfull,
    output reg             rempty,
    output [WIDTH-1:0]     rdata
);

    localparam AW = $clog2(DEPTH);   // RAM address width
    localparam PW = AW + 1;          // pointer width (extra wrap bit)

    // ----------------------------------------------------------
    // Pointers: binary and Gray-code registers
    // ----------------------------------------------------------
    reg  [PW-1:0] wbin;              // write binary pointer
    reg  [PW-1:0] wgray;             // write Gray pointer (wptr)
    reg  [PW-1:0] rbin;              // read binary pointer
    reg  [PW-1:0] rgray;             // read Gray pointer (rptr)

    // Synchronized pointers
    reg  [PW-1:0] wptr_sync_q1, wptr_sync_q2;   // write ptr synced into rclk domain
    reg  [PW-1:0] rptr_sync_q1, rptr_sync_q2;   // read ptr synced into wclk domain

    wire [PW-1:0] wptr_syn = wptr_sync_q2;
    wire [PW-1:0] rptr_syn = rptr_sync_q2;

    // ----------------------------------------------------------
    // Part 2: Data write controller
    // ----------------------------------------------------------
    wire [PW-1:0] wbin_next  = wbin + {{(PW-1){1'b0}}, (winc & ~wfull)};
    wire [PW-1:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    // Full: next Gray write pointer equals read Gray pointer with
    // the two MSBs inverted and remaining bits equal
    wire wfull_val = (wgray_next == {~rptr_syn[PW-1:PW-2], rptr_syn[PW-3:0]});

    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            wbin  <= {PW{1'b0}};
            wgray <= {PW{1'b0}};
            wfull <= 1'b0;
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
            wfull <= wfull_val;
        end
    end

    // ----------------------------------------------------------
    // Part 3: Data read controller
    // ----------------------------------------------------------
    wire [PW-1:0] rbin_next  = rbin + {{(PW-1){1'b0}}, (rinc & ~rempty)};
    wire [PW-1:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    // Empty: next Gray read pointer equals synchronized write Gray pointer
    wire rempty_val = (rgray_next == wptr_syn);

    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            rbin   <= {PW{1'b0}};
            rgray  <= {PW{1'b0}};
            rempty <= 1'b1;
        end else begin
            rbin   <= rbin_next;
            rgray  <= rgray_next;
            rempty <= rempty_val;
        end
    end

    // ----------------------------------------------------------
    // Part 4: Read pointer synchronizer (rclk -> wclk), 2-stage
    // ----------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            rptr_sync_q1 <= {PW{1'b0}};
            rptr_sync_q2 <= {PW{1'b0}};
        end else begin
            rptr_sync_q1 <= rgray;
            rptr_sync_q2 <= rptr_sync_q1;
        end
    end

    // ----------------------------------------------------------
    // Part 5: Write pointer synchronizer (wclk -> rclk), 2-stage
    // ----------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            wptr_sync_q1 <= {PW{1'b0}};
            wptr_sync_q2 <= {PW{1'b0}};
        end else begin
            wptr_sync_q1 <= wgray;
            wptr_sync_q2 <= wptr_sync_q1;
        end
    end

    // ----------------------------------------------------------
    // Part 1: Dual-port RAM storage
    // ----------------------------------------------------------
    wire wenc = winc & ~wfull;
    wire renc = rinc & ~rempty;

    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (wenc),
        .waddr (wbin[AW-1:0]),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (renc),
        .raddr (rbin[AW-1:0]),
        .rdata (rdata)
    );

endmodule
