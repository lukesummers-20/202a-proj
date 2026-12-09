// ----------------------------------------------------------------------------
// fifo_async.sv
// Asynchronous FIFO with Gray-coded pointers and two-flop synchronizers.
//
// Notes:
//   - DEPTH must be a power of two (and at least 2) so that the Gray-coded
//     pointers wrap correctly.
//   - Pointers carry one extra bit (AW+1 bits) to distinguish full from empty.
//   - Full:  write pointer Gray code equals the synchronized read pointer with
//            the two MSBs inverted and all other bits equal.
//   - Empty: read pointer Gray code equals the synchronized write pointer.
//   - Resets are active high and each reset only clears its own clock domain.
// ----------------------------------------------------------------------------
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

    localparam int AW = $clog2(DEPTH);   // memory address width
    localparam int PW = AW + 1;          // pointer width (extra wrap bit)

    // Memory
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Write-domain signals
    logic [PW-1:0] w_bin;
    logic [PW-1:0] w_bin_next;
    logic [PW-1:0] w_gray;
    logic [PW-1:0] w_gray_next;
    logic          w_full_next;
    logic [PW-1:0] r_gray_sync_w1;
    logic [PW-1:0] r_gray_sync_w2;

    // Read-domain signals
    logic [PW-1:0] r_bin;
    logic [PW-1:0] r_bin_next;
    logic [PW-1:0] r_gray;
    logic [PW-1:0] r_gray_next;
    logic          r_empty_next;
    logic [PW-1:0] w_gray_sync_r1;
    logic [PW-1:0] w_gray_sync_r2;

    // ------------------------------------------------------------------------
    // Write-side pointer and full logic
    // ------------------------------------------------------------------------
    assign w_bin_next  = w_bin + {{(PW-1){1'b0}}, (w_inc & ~w_full)};
    assign w_gray_next = (w_bin_next >> 1) ^ w_bin_next;

    // Full: MSB differs, all other bits equal (Gray-code comparison)
    assign w_full_next = (w_gray_next == {~r_gray_sync_w2[PW-1:PW-2], r_gray_sync_w2[PW-3:0]});

    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            w_bin  <= '0;
            w_gray <= '0;
            w_full <= 1'b0;
        end else begin
            w_bin  <= w_bin_next;
            w_gray <= w_gray_next;
            w_full <= w_full_next;
        end
    end

    // Write to memory when enabled and not full
    always_ff @(posedge w_clk) begin
        if (w_inc && !w_full) begin
            mem[w_bin[AW-1:0]] <= w_data;
        end
    end

    // Synchronize read pointer (Gray) into write domain: two flops in series
    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            r_gray_sync_w1 <= '0;
            r_gray_sync_w2 <= '0;
        end else begin
            r_gray_sync_w1 <= r_gray;
            r_gray_sync_w2 <= r_gray_sync_w1;
        end
    end

    // ------------------------------------------------------------------------
    // Read-side pointer and empty logic
    // ------------------------------------------------------------------------
    assign r_bin_next  = r_bin + {{(PW-1){1'b0}}, (r_inc & ~r_empty)};
    assign r_gray_next = (r_bin_next >> 1) ^ r_bin_next;

    // Empty: pointers identical
    assign r_empty_next = (r_gray_next == w_gray_sync_r2);

    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            r_bin   <= '0;
            r_gray  <= '0;
            r_empty <= 1'b1;
        end else begin
            r_bin   <= r_bin_next;
            r_gray  <= r_gray_next;
            r_empty <= r_empty_next;
        end
    end

    // Synchronize write pointer (Gray) into read domain: two flops in series
    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            w_gray_sync_r1 <= '0;
            w_gray_sync_r2 <= '0;
        end else begin
            w_gray_sync_r1 <= w_gray;
            w_gray_sync_r2 <= w_gray_sync_r1;
        end
    end

    // Read data (memory read addressed by lower AW bits of read pointer)
    assign r_data = mem[r_bin[AW-1:0]];

endmodule
