// ============================================================================
// Asynchronous FIFO
//  - Dual-clock FIFO with independent write (w_clk) and read (r_clk) domains
//  - Gray-coded read/write pointers with one extra MSB for wrap detection
//  - Two-flop synchronizers for pointer crossing between clock domains
//  - Registered full / empty flags
//  - DEPTH must be a power of two (and >= 2)
// ============================================================================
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

    // -------------------------------------------------------------------------
    // Local parameters
    // -------------------------------------------------------------------------
    localparam int ADDR_WIDTH = $clog2(DEPTH);
    localparam int PTR_WIDTH  = ADDR_WIDTH + 1;   // extra bit for overflow

    // -------------------------------------------------------------------------
    // Memory
    // -------------------------------------------------------------------------
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // -------------------------------------------------------------------------
    // Pointer registers
    // -------------------------------------------------------------------------
    logic [PTR_WIDTH-1:0] wbin,  wgray;
    logic [PTR_WIDTH-1:0] rbin,  rgray;

    logic [PTR_WIDTH-1:0] wbin_next, wgray_next;
    logic [PTR_WIDTH-1:0] rbin_next, rgray_next;

    // Synchronized pointers
    logic [PTR_WIDTH-1:0] rgray_sync_w1, rgray_sync_w2; // read ptr -> write domain
    logic [PTR_WIDTH-1:0] wgray_sync_r1, wgray_sync_r2; // write ptr -> read domain

    logic w_full_next;
    logic r_empty_next;

    // -------------------------------------------------------------------------
    // Binary -> Gray conversion
    // -------------------------------------------------------------------------
    function automatic logic [PTR_WIDTH-1:0] bin2gray (input logic [PTR_WIDTH-1:0] b);
        bin2gray = (b >> 1) ^ b;
    endfunction

    // -------------------------------------------------------------------------
    // Write domain: pointer update and full generation
    // -------------------------------------------------------------------------
    assign wbin_next  = wbin + {{(PTR_WIDTH-1){1'b0}}, (w_inc & ~w_full)};
    assign wgray_next = bin2gray(wbin_next);

    // Full: next write gray equals read gray with MSB inverted and all other bits equal
    assign w_full_next = (wgray_next == {~rgray_sync_w2[PTR_WIDTH-1],
                                          rgray_sync_w2[PTR_WIDTH-2:0]});

    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            wbin  <= '0;
            wgray <= '0;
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

    // -------------------------------------------------------------------------
    // Read domain: pointer update and empty generation
    // -------------------------------------------------------------------------
    assign rbin_next  = rbin + {{(PTR_WIDTH-1){1'b0}}, (r_inc & ~r_empty)};
    assign rgray_next = bin2gray(rbin_next);

    // Empty: next read gray equals synchronized write gray
    assign r_empty_next = (rgray_next == wgray_sync_r2);

    always_ff @(posedge r_clk) begin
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

    // Registered read data
    always_ff @(posedge r_clk) begin
        if (r_inc && !r_empty) begin
            r_data <= mem[rbin[ADDR_WIDTH-1:0]];
        end
    end

    // -------------------------------------------------------------------------
    // Synchronizers
    // -------------------------------------------------------------------------
    // Read pointer (gray) -> write clock domain
    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            rgray_sync_w1 <= '0;
            rgray_sync_w2 <= '0;
        end else begin
            rgray_sync_w1 <= rgray;
            rgray_sync_w2 <= rgray_sync_w1;
        end
    end

    // Write pointer (gray) -> read clock domain
    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            wgray_sync_r1 <= '0;
            wgray_sync_r2 <= '0;
        end else begin
            wgray_sync_r1 <= wgray;
            wgray_sync_r2 <= wgray_sync_r1;
        end
    end

endmodule
