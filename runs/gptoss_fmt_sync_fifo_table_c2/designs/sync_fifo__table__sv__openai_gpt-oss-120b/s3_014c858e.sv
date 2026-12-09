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
    // ------------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int WIDTH = 8;
    localparam int PTR_W = $clog2(DEPTH);

    // ------------------------------------------------------------------
    // Types (optional use of struct/enum – none needed for this simple FIFO)
    // ------------------------------------------------------------------

    // ------------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------------
    logic [WIDTH-1:0] fifo_mem [0:DEPTH-1];
    logic [PTR_W-1:0]  wr_ptr;
    logic [PTR_W-1:0]  rd_ptr;
    logic [2:0]        count;      // holds 0..4

    // ------------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------------
    logic write_act;
    logic read_act;

    // ------------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------------
    logic [PTR_W-1:0] next_wr_ptr;
    logic [PTR_W-1:0] next_rd_ptr;
    logic [2:0]       next_count;

    always_comb begin
        // Determine which operations are actually accepted this cycle
        write_act = wr_en && !full;
        read_act  = rd_en && !empty;

        // Default: retain current state
        next_wr_ptr = wr_ptr;
        next_rd_ptr = rd_ptr;
        next_count  = count;

        // Write side
        if (write_act) begin
            next_wr_ptr = wr_ptr + 1'b1;      // wrap automatically (2‑bit width)
            next_count  = next_count + 1'b1;
        end

        // Read side
        if (read_act) begin
            next_rd_ptr = rd_ptr + 1'b1;      // wrap automatically
            next_count  = next_count - 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            rd_data <= '0;
            full    <= 1'b0;
            empty   <= 1'b1;
            count   <= 3'd0;
            wr_ptr  <= '0;
            rd_ptr  <= '0;
        end else begin
            // Write the data if the write is accepted
            if (write_act) begin
                fifo_mem[wr_ptr] <= wr_data;
            end

            // Read the data if the read is accepted
            if (read_act) begin
                rd_data <= fifo_mem[rd_ptr];
            end

            // Update pointers and count
            wr_ptr <= next_wr_ptr;
            rd_ptr <= next_rd_ptr;
            count  <= next_count;

            // Update status flags
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end
endmodule
