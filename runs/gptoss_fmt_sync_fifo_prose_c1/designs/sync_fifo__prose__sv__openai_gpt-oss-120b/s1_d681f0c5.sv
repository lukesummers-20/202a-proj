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
    // Memory
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] write_ptr, read_ptr;
    logic [2:0] count;               // 0‑4

    // Control signals
    logic       write_accept, read_accept;
    logic [1:0] next_write_ptr, next_read_ptr;
    logic [2:0] next_count;
    logic       next_full, next_empty;

    // --------------------------------------------------------------------
    // Combinational logic: determine next state and control signals
    // --------------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // Default: hold current values
        next_write_ptr = write_ptr;
        next_read_ptr  = read_ptr;
        next_count     = count;

        // Pointer updates
        if (write_accept) next_write_ptr = write_ptr + 1'b1;
        if (read_accept)  next_read_ptr  = read_ptr  + 1'b1;

        // Counter update
        if (write_accept && !read_accept)       next_count = count + 1'b1;
        else if (!write_accept && read_accept)  next_count = count - 1'b1;
        // else (both or none) count unchanged

        // Flags derived from next count
        next_full  = (next_count == 3'd4);
        next_empty = (next_count == 3'd0);
    end

    // --------------------------------------------------------------------
    // Sequential logic: state registers, memory write, read data register
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            write_ptr <= 2'd0;
            read_ptr  <= 2'd0;
            count     <= 3'd0;
            full      <= 1'b0;
            empty     <= 1'b1;
            rd_data   <= 8'd0;
        end else begin
            // Memory write
            if (write_accept) begin
                mem[write_ptr] <= wr_data;
            end

            // Read data capture
            if (read_accept) begin
                rd_data <= mem[read_ptr];
            end

            // State updates
            write_ptr <= next_write_ptr;
            read_ptr  <= next_read_ptr;
            count     <= next_count;
            full      <= next_full;
            empty     <= next_empty;
        end
    end
endmodule
