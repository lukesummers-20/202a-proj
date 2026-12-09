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
    localparam DEPTH = 4;
    localparam ADDR_W = 2; // log2(DEPTH)

    // -----------------------------------------------------------------
    // Storage
    // -----------------------------------------------------------------
    logic [7:0] fifo_mem [0:DEPTH-1];

    // -----------------------------------------------------------------
    // Pointers and count
    // -----------------------------------------------------------------
    logic [ADDR_W-1:0] wr_ptr;
    logic [ADDR_W-1:0] rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] count; // can hold values 0..4

    // -----------------------------------------------------------------
    // Control signals
    // -----------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;

    // -----------------------------------------------------------------
    // Combinational logic
    // -----------------------------------------------------------------
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;
    end

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            wr_ptr       <= '0;
            rd_ptr       <= '0;
            count        <= '0;
            rd_data      <= 8'd0;
            full         <= 1'b0;
            empty        <= 1'b1;
        end else begin
            // Write data
            if (write_accepted) begin
                fifo_mem[wr_ptr] <= wr_data;
            end

            // Read data
            if (read_accepted) begin
                rd_data <= fifo_mem[rd_ptr];
            end

            // Update pointers
            if (write_accepted) begin
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (read_accepted) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            // Update count
            count <= count + (write_accepted ? 1'b1 : 1'b0)
                          - (read_accepted  ? 1'b1 : 1'b0);

            // Update status flags (registered)
            full  <= ((count + (write_accepted ? 1'b1 : 1'b0) - (read_accepted  ? 1'b1 : 1'b0)) == DEPTH);
            empty <= ((count + (write_accepted ? 1'b1 : 1'b0) - (read_accepted  ? 1'b1 : 1'b0)) == 0);
        end
    end

endmodule
