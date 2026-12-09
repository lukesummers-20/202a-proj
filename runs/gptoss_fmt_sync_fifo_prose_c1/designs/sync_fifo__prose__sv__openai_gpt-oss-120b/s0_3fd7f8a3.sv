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

    // Pointers and count
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt;               // 0 .. 4

    // Control signals
    logic write_acc, read_acc;
    logic [2:0] cnt_next;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [7:0] rd_data_next;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // Accept conditions
        write_acc = wr_en && !full;
        read_acc  = rd_en && !empty;

        // Default next values (hold current state)
        cnt_next      = cnt;
        wr_ptr_next   = wr_ptr;
        rd_ptr_next   = rd_ptr;
        rd_data_next  = rd_data;

        // Count update
        if (write_acc) cnt_next = cnt_next + 1;
        if (read_acc)  cnt_next = cnt_next - 1;

        // Pointer updates
        if (write_acc) wr_ptr_next = wr_ptr + 1;
        if (read_acc)  rd_ptr_next = rd_ptr + 1;

        // Read data output
        if (read_acc) rd_data_next = mem[rd_ptr];
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset
            wr_ptr   <= 2'b0;
            rd_ptr   <= 2'b0;
            cnt      <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Write into memory
            if (write_acc) mem[wr_ptr] <= wr_data;

            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Update status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);

            // Update read data register
            rd_data <= rd_data_next;
        end
    end

endmodule
