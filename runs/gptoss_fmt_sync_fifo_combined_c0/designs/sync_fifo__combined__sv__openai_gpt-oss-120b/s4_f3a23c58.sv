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

    // storage
    logic [7:0] mem [0:3];

    // pointers
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;

    // count of stored items (0..4)
    logic [2:0] count;
    logic [2:0] next_count;

    // accept signals
    logic write_accept;
    logic read_accept;

    // combinational logic for accept signals
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
    end

    // next count logic
    always_comb begin
        // default: no change
        next_count = count;
        if (write_accept && !read_accept)
            next_count = count + 3'd1;
        else if (!write_accept && read_accept)
            next_count = count - 3'd1;
        // when both accepted or both ignored, count stays the same
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            count    <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write data into FIFO
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // read data from FIFO
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // update pointers
            if (write_accept) wr_ptr <= wr_ptr + 2'd1;
            if (read_accept)  rd_ptr <= rd_ptr + 2'd1;

            // update count and flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end

endmodule
