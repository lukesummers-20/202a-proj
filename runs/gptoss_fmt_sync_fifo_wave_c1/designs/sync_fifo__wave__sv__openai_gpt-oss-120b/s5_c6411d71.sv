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

    // --------------------------------------------------------------------
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH);   // 2 bits for depth 4

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // --------------------------------------------------------------------
    // Pointers and counter
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] cnt;   // can represent 0..4

    // --------------------------------------------------------------------
    // Helper signals: effective write/read enables
    // --------------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;

    // --------------------------------------------------------------------
    // Combinational logic for flags and effective enables
    // --------------------------------------------------------------------
    always_comb begin
        full  = (cnt == DEPTH);
        empty = (cnt == 0);
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            cnt    <= '0;
            rd_data <= 8'd0;
        end else begin
            // Write operation
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read operation
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update count (add write, subtract read)
            cnt <= cnt + (write_accepted ? 1'b1 : 1'b0)
                       - (read_accepted  ? 1'b1 : 1'b0);
        end
    end

endmodule
