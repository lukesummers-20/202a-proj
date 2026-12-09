// rtl/fifo_async.sv
// Asynchronous FIFO with Gray-coded read/write pointers and 2-flop synchronizers.
// DEPTH must be a power of two and at least 4.

module fifo_async #(
    parameter int DATA_WIDTH = 8,
    parameter int DEPTH      = 16
) (
    // Write domain
    input  logic                  w_clk,
    input  logic                  w_rst,
    input  logic                  w_inc,
    input  logic [DATA_WIDTH-1:0] w_data,
    output logic                  w_full,

    // Read domain
    input  logic                  r_clk,
    input  logic                  r_rst,
    input  logic                  r_inc,
    output logic [DATA_WIDTH-1:0] r_data,
    output logic                  r_empty
);

    localparam int ADDR_WIDTH = $clog2(DEPTH);

    // Memory
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Write-domain signals
    logic [ADDR_WIDTH:0] wbin;
    logic [ADDR_WIDTH:0] wgray;
    logic [ADDR_WIDTH:0] wbin_next;
    logic [ADDR_WIDTH:0] wgray_next;
    logic [ADDR_WIDTH:0] rq1_rgray;
    logic [ADDR_WIDTH:0] rq2_rgray;
    logic                w_full_next;

    // Read-domain signals
    logic [ADDR_WIDTH:0] rbin;
    logic [ADDR_WIDTH:0] rgray;
    logic [ADDR_WIDTH:0] rbin_next;
    logic [ADDR_WIDTH:0] rgray_next;
    logic [ADDR_WIDTH:0] wq1_wgray;
    logic [ADDR_WIDTH:0] wq2_wgray;
    logic                r_empty_next;

    // ------------------------------------------------------------------
    // Write pointer (binary + Gray) and full generation
    // ------------------------------------------------------------------
    assign wbin_next  = wbin + {{ADDR_WIDTH{1'b0}}, (w_inc & ~w_full)};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    // Full: the next Gray write pointer equals the synchronized read pointer
    // with its two MSBs inverted (Gray equivalent of MSB differing while
    // all other bits match).
    assign w_full_next = (wgray_next ==
                          {~rq2_rgray[ADDR_WIDTH:ADDR_WIDTH-1], rq2_rgray[ADDR_WIDTH-2:0]});

    always_ff @(posedge w_clk or posedge w_rst) begin
        if (w_rst) begin
            wbin   <= '0;
            wgray  <= '0;
            w_full <= 1'b0;
        end else begin
            wbin   <= wbin_next;
            wgray  <= wgray_next;
            w_full <= w_full_next;
        end
    end

    // Memory write
    always_ff @(posedge w_clk) begin
        if (w_inc && !w_full) begin
            mem[wbin[ADDR_WIDTH-1:0]] <= w_data;
        end
    end

    // Synchronize read Gray pointer into write domain (2 flops)
    always_ff @(posedge w_clk or posedge w_rst) begin
        if (w_rst) begin
            rq1_rgray <= '0;
            rq2_rgray <= '0;
        end else begin
            rq1_rgray <= rgray;
            rq2_rgray <= rq1_rgray;
        end
    end

    // ------------------------------------------------------------------
    // Read pointer (binary + Gray) and empty generation
    // ------------------------------------------------------------------
    assign rbin_next  = rbin + {{ADDR_WIDTH{1'b0}}, (r_inc & ~r_empty)};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    // Empty: next Gray read pointer equals synchronized write pointer
    assign r_empty_next = (rgray_next == wq2_wgray);

    always_ff @(posedge r_clk or posedge r_rst) begin
        if (r_rst) begin
            rbin    <= '0;
            rgray   <= '0;
            r_empty <= 1'b1;
        end else begin
            rbin    <= rbin_next;
            rgray   <= rgray_next;
            r_empty <= r_empty_next;
        end
    end

    // Synchronize write Gray pointer into read domain (2 flops)
    always_ff @(posedge r_clk or posedge r_rst) begin
        if (r_rst) begin
            wq1_wgray <= '0;
            wq2_wgray <= '0;
        end else begin
            wq1_wgray <= wgray;
            wq2_wgray <= wq1_wgray;
        end
    end

    // Read data (FWFT: head of FIFO is presented while not empty)
    assign r_data = mem[rbin[ADDR_WIDTH-1:0]];

endmodule
