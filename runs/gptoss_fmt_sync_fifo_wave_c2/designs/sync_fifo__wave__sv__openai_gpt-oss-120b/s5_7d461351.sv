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

    // ------------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2; // log2(DEPTH)

    // ------------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // Pointers and count
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [2:0]       count;    // can hold values 0..4

    // ------------------------------------------------------------------
    // Write and read enable after considering full/empty
    // ------------------------------------------------------------------
    logic w_inc, r_inc;

    assign w_inc = wr_en && !full;   // write accepted only if not full
    assign r_inc = rd_en && !empty;  // read accepted only if not empty

    // ------------------------------------------------------------------
    // Sequential logic: pointers, count, memory write, output register
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            rd_data <= 8'd0;
        end else begin
            // Write data
            if (w_inc) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1; // wrap automatically (2 bits)
            end

            // Read data
            if (r_inc) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1; // wrap automatically
            end

            // Update count
            count <= count + w_inc - r_inc;
        end
    end

    // ------------------------------------------------------------------
    // Combinational status signals
    // ------------------------------------------------------------------
    always_comb begin
        empty = (count == 3'd0);
        full  = (count == 3'd4);
    end

endmodule
