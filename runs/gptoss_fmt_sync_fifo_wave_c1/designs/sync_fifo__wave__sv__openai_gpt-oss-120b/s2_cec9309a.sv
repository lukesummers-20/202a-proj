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

    // storage for 4 entries
    logic [7:0] mem [0:3];

    // read & write pointers (mod‑4)
    logic [1:0] rd_ptr, wr_ptr;

    // count of stored items (0‑4)
    logic [2:0] count;

    // combinational control signals
    logic write_enable, read_enable;

    // determine if a write or read can be performed this cycle
    assign write_enable = wr_en && !full;
    assign read_enable  = rd_en && !empty;

    // status flags derived from count
    assign empty = (count == 3'd0);
    assign full  = (count == 3'd4);

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr      <= 2'd0;
            wr_ptr      <= 2'd0;
            count       <= 3'd0;
            rd_data     <= 8'd0;
        end else begin
            // write data into FIFO
            if (write_enable) begin
                mem[wr_ptr] <= wr_data;
            end

            // read data from FIFO
            if (read_enable) begin
                rd_data <= mem[rd_ptr];
            end

            // advance pointers as needed
            if (write_enable) wr_ptr <= wr_ptr + 1'b1;
            if (read_enable)  rd_ptr <= rd_ptr + 1'b1;

            // update count (write adds, read subtracts)
            count <= count + write_enable - read_enable;
        end
    end

endmodule
