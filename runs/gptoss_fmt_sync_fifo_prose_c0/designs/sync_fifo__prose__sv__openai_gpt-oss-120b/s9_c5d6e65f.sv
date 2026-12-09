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
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] count;   // can represent 0‑4

    // Acceptance flags
    logic write_accept;
    logic read_accept;

    // Next‑state combinational logic
    logic [1:0] wr_ptr_next;
    logic [1:0] rd_ptr_next;
    logic [2:0] count_next;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // default to current values
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        count_next  = count;

        if (write_accept) begin
            wr_ptr_next = wr_ptr + 2'd1;
            count_next  = count_next + 3'd1;
        end
        if (read_accept) begin
            rd_ptr_next = rd_ptr + 2'd1;
            count_next  = count_next - 3'd1;
        end
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count   <= 3'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            count  <= count_next;

            // Update status flags (registered)
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);

            // Write data if accepted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Read data if accepted
            if (read_accept) rd_data <= mem[rd_ptr];
        end
    end
endmodule
