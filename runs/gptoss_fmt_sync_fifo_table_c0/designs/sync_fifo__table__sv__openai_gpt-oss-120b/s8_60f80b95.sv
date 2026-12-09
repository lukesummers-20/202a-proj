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

    // Memory storage (depth 4, width 8)
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] rd_ptr;
    logic [1:0] wr_ptr;
    logic [2:0] cnt;          // range 0..4

    // Handshake signals
    logic write_acc;
    logic read_acc;

    // Next‑state combinational logic
    logic [1:0] next_rd_ptr;
    logic [1:0] next_wr_ptr;
    logic [2:0] next_cnt;

    always_comb begin
        write_acc = wr_en && (cnt != 3'd4);
        read_acc  = rd_en && (cnt != 3'd0);

        // Default next values (hold current state)
        next_cnt     = cnt;
        next_rd_ptr  = rd_ptr;
        next_wr_ptr  = wr_ptr;

        // Update count
        if (write_acc) next_cnt = next_cnt + 1'b1;
        if (read_acc)  next_cnt = next_cnt - 1'b1;

        // Update pointers
        if (write_acc) next_wr_ptr = wr_ptr + 1'b1;
        if (read_acc)  next_rd_ptr = rd_ptr + 1'b1;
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
            cnt    <= next_cnt;
            rd_ptr <= next_rd_ptr;
            wr_ptr <= next_wr_ptr;

            // Registered status flags
            full  <= (next_cnt == 3'd4);
            empty <= (next_cnt == 3'd0);

            // Read operation
            if (read_acc) rd_data <= mem[rd_ptr];

            // Write operation
            if (write_acc) mem[wr_ptr] <= wr_data;
        end
    end

endmodule
