// rtl/fifo_async.sv
// Asynchronous FIFO with Gray-coded read/write pointers and two-flop
// cross-clock synchronizers. DEPTH must be a power of two (>= 4).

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
    output logic                  r_empty,
    output logic [DATA_WIDTH-1:0] r_data
);

    localparam int ADDR_WIDTH = $clog2(DEPTH);
    localparam int PTR_WIDTH  = ADDR_WIDTH + 1;   // one extra bit for wrap detection

    // Storage
    logic [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    // Write-domain pointers
    logic [PTR_WIDTH-1:0] wbin, wbin_next;
    logic [PTR_WIDTH-1:0] wgray, wgray_next;
    logic                 wen;
    logic                 w_full_next;

    // Read-domain pointers
    logic [PTR_WIDTH-1:0] rbin, rbin_next;
    logic [PTR_WIDTH-1:0] rgray, rgray_next;
    logic                 ren;
    logic                 r_empty_next;

    // Synchronizers (two registers in series)
    logic [PTR_WIDTH-1:0] wq1_rgray, wq2_rgray;   // read pointer -> write domain
    logic [PTR_WIDTH-1:0] rq1_wgray, rq2_wgray;   // write pointer -> read domain

    // Full comparison pattern: MSB and second MSB of the synchronized read
    // pointer inverted, all lower bits identical (extra-bit wrap condition).
    logic [PTR_WIDTH-1:0] full_cmp;

    // ------------------------------------------------------------------
    // Write domain
    // ------------------------------------------------------------------
    assign wen       = w_inc & ~w_full;
    assign wbin_next = wbin + {{(PTR_WIDTH-1){1'b0}}, wen};
    assign wgray_next = (wbin_next >> 1) ^ wbin_next;

    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            wbin  <= '0;
            wgray <= '0;
        end else begin
            wbin  <= wbin_next;
            wgray <= wgray_next;
        end
    end

    always_ff @(posedge w_clk) begin
        if (wen) begin
            mem[wbin[ADDR_WIDTH-1:0]] <= w_data;
        end
    end

    // Synchronize read pointer into write domain
    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            wq1_rgray <= '0;
            wq2_rgray <= '0;
        end else begin
            wq1_rgray <= rgray;
            wq2_rgray <= wq1_rgray;
        end
    end

    // Full: next write pointer equals synchronized read pointer with
    // MSB and second MSB inverted (and all other bits equal).
    assign full_cmp = {~wq2_rgray[PTR_WIDTH-1],
                       ~wq2_rgray[PTR_WIDTH-2],
                       wq2_rgray[PTR_WIDTH-3:0]};

    assign w_full_next = (wgray_next == full_cmp);

    always_ff @(posedge w_clk) begin
        if (w_rst) begin
            w_full <= 1'b0;
        end else begin
            w_full <= w_full_next;
        end
    end

    // ------------------------------------------------------------------
    // Read domain
    // ------------------------------------------------------------------
    assign ren       = r_inc & ~r_empty;
    assign rbin_next = rbin + {{(PTR_WIDTH-1){1'b0}}, ren};
    assign rgray_next = (rbin_next >> 1) ^ rbin_next;

    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            rbin  <= '0;
            rgray <= '0;
        end else begin
            rbin  <= rbin_next;
            rgray <= rgray_next;
        end
    end

    // Synchronize write pointer into read domain
    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            rq1_wgray <= '0;
            rq2_wgray <= '0;
        end else begin
            rq1_wgray <= wgray;
            rq2_wgray <= rq1_wgray;
        end
    end

    // Empty: next read pointer equals synchronized write pointer
    assign r_empty_next = (rgray_next == rq2_wgray);

    always_ff @(posedge r_clk) begin
        if (r_rst) begin
            r_empty <= 1'b1;
        end else begin
            r_empty <= r_empty_next;
        end
    end

    // Read data presented at the current read address
    assign r_data = mem[rbin[ADDR_WIDTH-1:0]];

endmodule
