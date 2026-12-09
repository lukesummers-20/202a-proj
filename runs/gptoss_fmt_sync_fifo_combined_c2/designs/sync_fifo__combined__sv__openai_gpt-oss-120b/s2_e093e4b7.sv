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
    localparam int DEPTH = 4;
    localparam int PTR_W = 2; // log2(DEPTH)

    // -----------------------------------------------------------------
    // Internal storage
    // -----------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // Pointers and count
    logic [PTR_W-1:0] rd_ptr, wr_ptr;
    logic [2:0]        cnt;        // range 0..4

    // Control signals
    logic write_accepted;
    logic read_accepted;

    // Next-state combinational logic
    logic [PTR_W-1:0] next_wr_ptr;
    logic [PTR_W-1:0] next_rd_ptr;
    logic [2:0]       next_cnt;

    always_comb begin
        // Acceptance conditions
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // Count update
        next_cnt = cnt + (write_accepted ? 3'd1 : 3'd0)
                         - (read_accepted  ? 3'd1 : 3'd0);

        // Pointer updates (wrap around modulo DEPTH)
        next_wr_ptr = (wr_ptr + (write_accepted ? 2'b01 : 2'b00)) & 2'b11;
        next_rd_ptr = (rd_ptr + (read_accepted  ? 2'b01 : 2'b00)) & 2'b11;
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write to memory if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read from memory if accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers and count
            rd_ptr <= next_rd_ptr;
            wr_ptr <= next_wr_ptr;
            cnt    <= next_cnt;

            // Update status flags
            full  <= (next_cnt == 3'd4);
            empty <= (next_cnt == 3'd0);
        end
    end

endmodule
