module sync_fifo (
    input  logic       clk,      // clock
    input  logic       rst_n,    // active-low synchronous reset
    input  logic       wr_en,    // write request
    input  logic [7:0] wr_data,  // data to write
    input  logic       rd_en,    // read request
    output logic [7:0] rd_data,  // data of the most recent accepted read (registered)
    output logic       full,     // 1 when 4 items are stored
    output logic       empty     // 1 when 0 items are stored
);

    // --------------------------------------------------------------------
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2;            // $clog2(DEPTH)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];
    logic [PTR_W-1:0] wptr, rptr;        // write and read pointers
    logic [2:0]       cnt;               // number of stored items (0..4)

    // --------------------------------------------------------------------
    // Combinational helpers
    // --------------------------------------------------------------------
    logic w_acc, r_acc;
    logic [2:0] cnt_next;

    assign w_acc = wr_en && !full;
    assign r_acc = rd_en && !empty;

    assign cnt_next = cnt + w_acc - r_acc;

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous active‑low reset
            wptr     <= '0;
            rptr     <= '0;
            cnt      <= '0;
            rd_data  <= '0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data
            if (w_acc) begin
                mem[wptr] <= wr_data;
            end

            // Read data (capture before pointer increment)
            if (r_acc) begin
                rd_data <= mem[rptr];
            end

            // Update pointers
            if (w_acc) begin
                wptr <= wptr + 1'b1;
            end
            if (r_acc) begin
                rptr <= rptr + 1'b1;
            end

            // Update count and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == DEPTH);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
