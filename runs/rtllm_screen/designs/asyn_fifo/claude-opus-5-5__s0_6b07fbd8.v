`timescale 1ns/1ns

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

    // binary pointers (one extra bit for wrap detection)
    reg  [ADDR_WIDTH:0] waddr_bin;
    reg  [ADDR_WIDTH:0] raddr_bin;

    // gray-coded pointers
    reg  [ADDR_WIDTH:0] wptr;
    reg  [ADDR_WIDTH:0] rptr;

    // synchronizer registers
    reg  [ADDR_WIDTH:0] wptr_buff;
    reg  [ADDR_WIDTH:0] wptr_syn;
    reg  [ADDR_WIDTH:0] rptr_buff;
    reg  [ADDR_WIDTH:0] rptr_syn;

    wire wen;
    wire ren;
    wire [ADDR_WIDTH-1:0] waddr;
    wire [ADDR_WIDTH-1:0] raddr;

    assign wen = winc & ~wfull;
    assign ren = rinc & ~rempty;

    //---------------- write controller ----------------
    always @(posedge wclk or negedge wrstn) begin
        if (~wrstn)
            waddr_bin <= {(ADDR_WIDTH+1){1'b0}};
        else if (wen)
            waddr_bin <= waddr_bin + 1'b1;
    end

    always @(posedge wclk or negedge wrstn) begin
        if (~wrstn)
            wptr <= {(ADDR_WIDTH+1){1'b0}};
        else
            wptr <= waddr_bin ^ (waddr_bin >> 1);
    end

    //---------------- read controller -----------------
    always @(posedge rclk or negedge rrstn) begin
        if (~rrstn)
            raddr_bin <= {(ADDR_WIDTH+1){1'b0}};
        else if (ren)
            raddr_bin <= raddr_bin + 1'b1;
    end

    always @(posedge rclk or negedge rrstn) begin
        if (~rrstn)
            rptr <= {(ADDR_WIDTH+1){1'b0}};
        else
            rptr <= raddr_bin ^ (raddr_bin >> 1);
    end

    //---------------- read pointer synchronizer (to wclk) ----------------
    always @(posedge wclk or negedge wrstn) begin
        if (~wrstn) begin
            rptr_buff <= {(ADDR_WIDTH+1){1'b0}};
            rptr_syn  <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            rptr_buff <= rptr;
            rptr_syn  <= rptr_buff;
        end
    end

    //---------------- write pointer synchronizer (to rclk) ---------------
    always @(posedge rclk or negedge rrstn) begin
        if (~rrstn) begin
            wptr_buff <= {(ADDR_WIDTH+1){1'b0}};
            wptr_syn  <= {(ADDR_WIDTH+1){1'b0}};
        end else begin
            wptr_buff <= wptr;
            wptr_syn  <= wptr_buff;
        end
    end

    //---------------- full / empty ----------------
    assign wfull  = (wptr == {~rptr_syn[ADDR_WIDTH:ADDR_WIDTH-1], rptr_syn[ADDR_WIDTH-2:0]});
    assign rempty = (rptr == wptr_syn);

    //---------------- RAM ----------------
    assign waddr = waddr_bin[ADDR_WIDTH-1:0];
    assign raddr = raddr_bin[ADDR_WIDTH-1:0];

    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (wen),
        .waddr (waddr),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (ren),
        .raddr (raddr),
        .rdata (rdata)
    );

endmodule
