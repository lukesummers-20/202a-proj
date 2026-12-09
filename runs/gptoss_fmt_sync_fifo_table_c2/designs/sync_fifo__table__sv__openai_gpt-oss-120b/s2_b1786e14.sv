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

    // pointers and counter
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] count;          // holds values 0 .. 4

    // combinational control signals
    logic       write_ok;
    logic       read_ok;
    logic [2:0] next_count;

    // ------------------------------------------------------------
    // Combinational logic
    // ------------------------------------------------------------
    always_comb begin
        write_ok   = wr_en && !full;   // write only when not full
        read_ok    = rd_en && !empty;  // read only when not empty

        // compute next count: n' = n + write_ok - read_ok
        next_count = count
                     + (write_ok ? 3'd1 : 3'd0)
                     - (read_ok  ? 3'd1 : 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            count   <= 3'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // write data if accepted
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // read data if accepted
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // update count and status flags (registered)
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end
endmodule
