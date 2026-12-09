// Dual-port RAM submodule: synchronous write on wclk, synchronous read on rclk
module dual_port_RAM #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                             wclk,
    input                             wenc,
    input      [$clog2(DEPTH)-1:0]    waddr,
    input      [WIDTH-1:0]            wdata,
    input                             rclk,
    input                             renc,
    input      [$clog2(DEPTH)-1:0]    raddr,
    output reg [WIDTH-1:0]            rdata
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

// Asynchronous FIFO top module
module asyn_fifo #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                   wclk,
    input                   rclk,
    input                   wrstn,
    input                   rrstn,
    input                   winc,
    input                   rinc,
    input  [WIDTH-1:0]      wdata,
    output reg              wfull,
    output reg              rempty,
    output [WIDTH-1:0]      rdata
);

    localparam AW = $clog2(DEPTH);

    // ---------------- Internal signals ----------------
    // Binary and Gray pointers (AW+1 bits: extra MSB for full/empty detection)
    reg  [AW:0] wbin;
    reg  [AW:0] wgray;
    reg  [AW:0] rbin;
    reg  [AW:0] rgray;

    wire [AW:0] wbin_next;
    wire [AW:0] wgray_next;
    wire [AW:0] rbin_next;
    wire [AW:0] rgray_next;

    // Synchronized pointers
    reg  [AW:0] wptr_buff1, wptr_buff2;   // write pointer synchronized into read clock domain
    reg  [AW:0] rptr_buff1, rptr_buff2;   // read pointer synchronized into write clock domain

    wire        wen;
    wire        ren;

    // ---------------- Write side ----------------
    assign wen = winc & ~wfull;
    assign wbin_next  = wbin + {{AW{1'b0}}, wen};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            wbin  <= {(AW+1){1'b0}};
            wgray <= {(AW+1){1'b0}};
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
        end
    end

    // Full detection: next write gray pointer equals read gray pointer with
    // MSB and second MSB inverted (synchronized into write domain)
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn)
            wfull <= 1'b0;
        else
            wfull <= (wgray_next == {~rptr_buff2[AW], ~rptr_buff2[AW-1], rptr_buff2[AW-2:0]});
    end

    // ---------------- Read side ----------------
    assign ren = rinc & ~rempty;
    assign rbin_next  = rbin + {{AW{1'b0}}, ren};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            rbin  <= {(AW+1){1'b0}};
            rgray <= {(AW+1){1'b0}};
        end else begin
            rbin  <= rbin_next;
            rgray <= rgray_next;
        end
    end

    // Empty detection: next read gray pointer equals synchronized write gray pointer
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn)
            rempty <= 1'b1;
        else
            rempty <= (rgray_next == wptr_buff2);
    end

    // ---------------- Pointer synchronizers ----------------
    // Read pointer -> write clock domain (two-stage)
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            rptr_buff1 <= {(AW+1){1'b0}};
            rptr_buff2 <= {(AW+1){1'b0}};
        end else begin
            rptr_buff1 <= rgray;
            rptr_buff2 <= rptr_buff1;
        end
    end

    // Write pointer -> read clock domain (two-stage)
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            wptr_buff1 <= {(AW+1){1'b0}};
            wptr_buff2 <= {(AW+1){1'b0}};
        end else begin
            wptr_buff1 <= wgray;
            wptr_buff2 <= wptr_buff1;
        end
    end

    // ---------------- Dual-port RAM instance ----------------
    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (wen),
        .waddr (wbin[AW-1:0]),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (ren),
        .raddr (rbin[AW-1:0]),
        .rdata (rdata)
    );

endmodule
