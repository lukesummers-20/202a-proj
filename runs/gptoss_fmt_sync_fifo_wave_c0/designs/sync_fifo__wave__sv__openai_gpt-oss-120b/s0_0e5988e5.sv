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
    localparam int PTRW  = $clog2(DEPTH);                 // write/read pointer width
    localparam int CNTW  = $clog2(DEPTH + 1);             // count width (0..DEPTH)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // --------------------------------------------------------------------
    // Pointers and count
    // --------------------------------------------------------------------
    logic [PTRW-1:0] wr_ptr;
    logic [PTRW-1:0] rd_ptr;
    logic [CNTW-1:0] count;

    // --------------------------------------------------------------------
    // Control signals (combinational)
    // --------------------------------------------------------------------
    logic write_ok;
    logic read_ok;
    logic [CNTW-1:0] next_count;

    always_comb begin
        write_ok   = wr_en && !full;
        read_ok    = rd_en && !empty;

        // Next count logic
        unique case ({write_ok, read_ok})
            2'b10:   next_count = count + 1'b1;   // write only
            2'b01:   next_count = count - 1'b1;   // read only
            default: next_count = count;          // both or none
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= '0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write side
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read side
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Count and status flags
            count <= next_count;
            full  <= (next_count == DEPTH);
            empty <= (next_count == 0);
        end
    end

endmodule
