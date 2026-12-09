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
    // Memory storage
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt, cnt_next;

    // Accepted operations
    logic accepted_write, accepted_read;

    // Determine whether write/read can be accepted this cycle
    always_comb begin
        accepted_write = wr_en && !full;
        accepted_read  = rd_en && !empty;
    end

    // Compute next counter value
    always_comb begin
        cnt_next = cnt;
        if (accepted_write && !accepted_read)
            cnt_next = cnt + 1;
        else if (accepted_read && !accepted_write)
            cnt_next = cnt - 1;
        // otherwise cnt_next stays the same (both or none)
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            cnt    <= 3'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // Write data if accepted
            if (accepted_write)
                mem[wr_ptr] <= wr_data;

            // Capture read data if accepted
            if (accepted_read)
                rd_data <= mem[rd_ptr];
            // else rd_data holds its previous value (implicit)

            // Update pointers
            if (accepted_write)
                wr_ptr <= wr_ptr + 1;
            if (accepted_read)
                rd_ptr <= rd_ptr + 1;

            // Update counter and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
