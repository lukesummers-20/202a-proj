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
    // -----------------------------------------------------------------
    // Parameters
    // -----------------------------------------------------------------
    localparam int DEPTH    = 4;
    localparam int PTR_W    = $clog2(DEPTH); // 2

    // -----------------------------------------------------------------
    // Storage
    // -----------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // -----------------------------------------------------------------
    // Pointers and count
    // -----------------------------------------------------------------
    logic [PTR_W-1:0] rd_ptr;
    logic [PTR_W-1:0] wr_ptr;
    logic [$clog2(DEPTH+1)-1:0] cnt; // 0..4

    // -----------------------------------------------------------------
    // Write / Read enable qualification
    // -----------------------------------------------------------------
    logic write_ok;
    logic read_ok;

    // qualified based on current status (registered flags)
    assign write_ok = wr_en && !full;
    assign read_ok  = rd_en && !empty;

    // -----------------------------------------------------------------
    // Next‑state count (combinational)
    // -----------------------------------------------------------------
    logic [$clog2(DEPTH+1)-1:0] next_cnt;
    always_comb begin
        next_cnt = cnt;
        if (write_ok) next_cnt = next_cnt + 1;
        if (read_ok)  next_cnt = next_cnt - 1;
    end

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            cnt      <= '0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= '0;
        end else begin
            // Write data
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read data
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update count and flags
            cnt   <= next_cnt;
            full  <= (next_cnt == DEPTH);
            empty <= (next_cnt == 0);
        end
    end
endmodule
