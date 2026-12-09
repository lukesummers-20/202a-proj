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
    // Parameters and local constants
    // --------------------------------------------------------------------
    parameter int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH); // width of pointer (2 bits)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // --------------------------------------------------------------------
    // Pointers and counter
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr;
    logic [PTR_W-1:0] rd_ptr;
    logic [2:0]       count;   // can count 0 … DEPTH

    // --------------------------------------------------------------------
    // Combinational request gating
    // --------------------------------------------------------------------
    logic write_req;
    logic read_req;

    always_comb begin
        write_req = wr_en && (count < DEPTH);
        read_req  = rd_en && (count > 0);
    end

    // --------------------------------------------------------------------
    // Status flags
    // --------------------------------------------------------------------
    assign full  = (count == DEPTH);
    assign empty = (count == 0);

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            rd_data <= '0;
        end else begin
            // Write operation (if permitted)
            if (write_req) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read operation (if permitted)
            if (read_req) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update item count
            count <= count
                     + (write_req ? 3'd1 : 3'd0)
                     - (read_req  ? 3'd1 : 3'd0);
        end
    end
endmodule
