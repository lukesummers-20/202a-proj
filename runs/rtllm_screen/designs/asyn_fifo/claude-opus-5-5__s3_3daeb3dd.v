//======================================================================
// Dual-port RAM
//======================================================================
module dual_port_RAM #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                           wclk,
    input                           wenc,
    input  [$clog2(DEPTH)-1:0]      waddr,
    input  [WIDTH-1:0]              wdata,
    input                           rclk,
    input                           renc,
    input  [$clog2(DEPTH)-1:0]      raddr,
    output reg [WIDTH-1:0]          rdata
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

//======================================================================
// Asynchronous FIFO
//======================================================================
module asyn_fifo #(
    parameter WIDTH = 8,
    parameter DEPTH = 16
)(
    input                   wclk,
    input                   rclk,
    input                   wrstn,
    input                   rrstn,
    input                   winc,
    input                   rinc,
    input  [WIDTH-1:0]      wdata,

    output wire             wfull,
    output wire             rempty,
    output wire [WIDTH-1:0] rdata
);

    localparam ADDR_WIDTH = $clog2(DEPTH);

    // binary pointers (one extra MSB for wrap detection)
    reg  [ADDR_WIDTH:0] waddr_bin;
    reg  [ADDR_WIDTH:0] raddr_bin;

    // gray-code pointers
    reg  [ADDR_WIDTH:0] wptr;
    reg  [ADDR_WIDTH:0] rptr;

    // synchronizer registers
    reg  [ADDR_WIDTH:0] wptr_buff, wptr_syn;
    reg  [ADDR_WIDTH:0] rptr_buff, rptr_syn;

    wire wen = winc & ~wfull;
    wire ren = rinc & ~rempty;

    wire [ADDR_WIDTH:0] waddr_bin_next = waddr_bin + {{ADDR_WIDTH{1'b0}}, wen};
    wire [ADDR_WIDTH:0] raddr_bin_next = raddr_bin + {{ADDR_WIDTH{1'b0}}, ren};

    //------------------------------------------------------------------
    // Write controller
    //------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (~wrstn) begin
            waddr_bin <= {(ADDR_WIDTH+1){1'b0}};
            wptr      <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            waddr_bin <= waddr_bin_next;
            wptr      <= waddr_bin_next ^ (waddr_bin_next >> 1);
        end
    end

    //------------------------------------------------------------------
    // Read controller
    //------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (~rrstn) begin
            raddr_bin <= {(ADDR_WIDTH+1){1'b0}};
            rptr      <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            raddr_bin <= raddr_bin_next;
            rptr      <= raddr_bin_next ^ (raddr_bin_next >> 1);
        end
    end

    //------------------------------------------------------------------
    // Read pointer synchronizer (into write clock domain)
    //------------------------------------------------------------------
    always @(posedge wclk or negedge wrstn) begin
        if (~wrstn) begin
            rptr_buff <= {(ADDR_WIDTH+1){1'b0}};
            rptr_syn  <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            rptr_buff <= rptr;
            rptr_syn  <= rptr_buff;
        end
    end

    //------------------------------------------------------------------
    // Write pointer synchronizer (into read clock domain)
    //------------------------------------------------------------------
    always @(posedge rclk or negedge rrstn) begin
        if (~rrstn) begin
            wptr_buff <= {(ADDR_WIDTH+1){1'b0}};
            wptr_syn  <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            wptr_buff <= wptr;
            wptr_syn  <= wptr_buff;
        end
    end

    //------------------------------------------------------------------
    // Full / Empty generation (Gray code comparison)
    //------------------------------------------------------------------
    assign wfull  = (wptr == {~rptr_syn[ADDR_WIDTH:ADDR_WIDTH-1],
                               rptr_syn[ADDR_WIDTH-2:0]});
    assign rempty = (rptr == wptr_syn);

    //------------------------------------------------------------------
    // Dual-port RAM instance
    //------------------------------------------------------------------
    dual_port_RAM #(
        .DEPTH (DEPTH),
        .WIDTH (WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (wen),
        .waddr (waddr_bin[ADDR_WIDTH-1:0]),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (ren),
        .raddr (raddr_bin[ADDR_WIDTH-1:0]),
        .rdata (rdata)
    );

endmodule
