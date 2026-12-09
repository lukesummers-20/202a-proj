// Dual-port RAM: synchronous write on wclk, synchronous read on rclk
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

// Asynchronous FIFO with Gray-code pointers and two-stage pointer synchronizers
module asyn_fifo #(
    parameter DEPTH = 16,
    parameter WIDTH = 8
)(
    input                   wclk,
    input                   rclk,
    input                   wrstn,   // active-low write reset
    input                   rrstn,   // active-low read reset
    input                   winc,
    input                   rinc,
    input  [WIDTH-1:0]      wdata,
    output reg              wfull,
    output reg              rempty,
    output [WIDTH-1:0]      rdata
);

    localparam AW = $clog2(DEPTH);   // RAM address width
    localparam PW = AW + 1;          // pointer width (extra MSB for wrap detection)

    // ---------------- Write domain ----------------
    reg  [PW-1:0] wbin;              // binary write pointer
    reg  [PW-1:0] wptr;              // Gray-coded write pointer
    reg  [PW-1:0] wq1_rptr;          // read pointer synchronizer stage 1 (wclk)
    reg  [PW-1:0] wq2_rptr;          // read pointer synchronizer stage 2 (wclk)

    wire [PW-1:0] wbin_next  = wbin + {{(PW-1){1'b0}}, (winc & ~wfull)};
    wire [PW-1:0] wgray_next = (wbin_next >> 1) ^ wbin_next;

    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            wbin <= {PW{1'b0}};
            wptr <= {PW{1'b0}};
        end else begin
            wbin <= wbin_next;
            wptr <= wgray_next;
        end
    end

    // Full: next Gray pointer equals read Gray pointer with MSB and 2nd MSB inverted
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn)
            wfull <= 1'b0;
        else
            wfull <= (wgray_next == {~wq2_rptr[PW-1:PW-2], wq2_rptr[PW-3:0]});
    end

    // Read pointer synchronizer (read domain -> write clock)
    always @(posedge wclk or negedge wrstn) begin
        if (!wrstn) begin
            wq1_rptr <= {PW{1'b0}};
            wq2_rptr <= {PW{1'b0}};
        end else begin
            wq1_rptr <= rptr_gray_sync_src;
            wq2_rptr <= wq1_rptr;
        end
    end

    // ---------------- Read domain ----------------
    reg  [PW-1:0] rbin;              // binary read pointer
    reg  [PW-1:0] rptr;              // Gray-coded read pointer
    reg  [PW-1:0] rq1_wptr;          // write pointer synchronizer stage 1 (rclk)
    reg  [PW-1:0] rq2_wptr;          // write pointer synchronizer stage 2 (rclk)

    wire [PW-1:0] rbin_next  = rbin + {{(PW-1){1'b0}}, (rinc & ~rempty)};
    wire [PW-1:0] rgray_next = (rbin_next >> 1) ^ rbin_next;

    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            rbin <= {PW{1'b0}};
            rptr <= {PW{1'b0}};
        end else begin
            rbin <= rbin_next;
            rptr <= rgray_next;
        end
    end

    // Empty: next Gray read pointer equals synchronized write pointer
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn)
            rempty <= 1'b1;
        else
            rempty <= (rgray_next == rq2_wptr);
    end

    // Write pointer synchronizer (write domain -> read clock)
    always @(posedge rclk or negedge rrstn) begin
        if (!rrstn) begin
            rq1_wptr <= {PW{1'b0}};
            rq2_wptr <= {PW{1'b0}};
        end else begin
            rq1_wptr <= wptr;
            rq2_wptr <= rq1_wptr;
        end
    end

    // ---------------- Dual-port RAM ----------------
    dual_port_RAM #(
        .DEPTH(DEPTH),
        .WIDTH(WIDTH)
    ) u_dual_port_RAM (
        .wclk  (wclk),
        .wenc  (winc & ~wfull),
        .waddr (wbin[AW-1:0]),
        .wdata (wdata),
        .rclk  (rclk),
        .renc  (rinc & ~rempty),
        .raddr (rbin[AW-1:0]),
        .rdata (rdata)
    );

endmodule
