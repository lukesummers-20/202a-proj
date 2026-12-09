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

    // Memory array
    logic [7:0] mem [0:3];

    // Pointers and counters
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] count;          // 0..4

    // Operation detection
    logic write_accepted, read_accepted;

    // Next‑state values
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] count_next;

    //--------------------------------------------------------------------
    // Combinational logic: determine accepted operations and next state
    //--------------------------------------------------------------------
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // Next pointers (circular buffer)
        wr_ptr_next = wr_ptr + (write_accepted ? 2'b01 : 2'b00);
        rd_ptr_next = rd_ptr + (read_accepted ? 2'b01 : 2'b00);

        // Next item count
        count_next = count;
        if (write_accepted && !read_accepted) begin
            count_next = count + 3'd1;
        end else if (read_accepted && !write_accepted) begin
            count_next = count - 3'd1;
        end
        // when both are accepted or none, count stays unchanged
    end

    //--------------------------------------------------------------------
    // Sequential logic: register state, memory, and output data
    //--------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count    <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write into memory if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Capture read data if accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            count  <= count_next;

            // Update status flags (registered)
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end

endmodule
