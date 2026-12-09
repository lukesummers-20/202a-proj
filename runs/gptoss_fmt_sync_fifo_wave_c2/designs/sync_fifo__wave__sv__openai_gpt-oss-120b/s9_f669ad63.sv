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
    // -------------------------------------------------------------------------
    // Parameters
    // -------------------------------------------------------------------------
    localparam int DEPTH      = 4;
    localparam int ADDR_WIDTH = $clog2(DEPTH);

    // -------------------------------------------------------------------------
    // Memory
    // -------------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // -------------------------------------------------------------------------
    // Pointers and counter
    // -------------------------------------------------------------------------
    logic [ADDR_WIDTH-1:0] wr_ptr, rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] count; // can hold values 0..DEPTH

    // -------------------------------------------------------------------------
    // Effective enable signals (write only if not full, read only if not empty)
    // -------------------------------------------------------------------------
    logic write_req;
    logic read_req;

    assign write_req = wr_en && !full;
    assign read_req  = rd_en && !empty;

    // -------------------------------------------------------------------------
    // Sequential logic: pointer & count update, memory write, read data capture
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= '0;
            rd_data  <= '0;
        end else begin
            // Write operation
            if (write_req) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr <= (wr_ptr + 1'b1) % DEPTH;
            end

            // Read operation (capture data before pointer increments)
            if (read_req) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= (rd_ptr + 1'b1) % DEPTH;
            end

            // Counter update
            // Increment for write, decrement for read
            // Net change is zero when both occur
            count <= count + (write_req ? 1'b1 : 1'b0) - (read_req ? 1'b1 : 1'b0);
        end
    end

    // -------------------------------------------------------------------------
    // Combinational status flags
    // -------------------------------------------------------------------------
    always_comb begin
        full  = (count == DEPTH);
        empty = (count == 0);
    end

endmodule
