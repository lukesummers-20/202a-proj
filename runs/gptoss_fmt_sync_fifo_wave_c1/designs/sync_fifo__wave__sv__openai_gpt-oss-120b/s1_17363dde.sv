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
    localparam int PTR_W = $clog2(DEPTH);        // pointer width
    localparam int CNT_W = $clog2(DEPTH + 1);    // count width (0..DEPTH)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];
    logic [PTR_W-1:0]         rd_ptr, wr_ptr;
    logic [CNT_W-1:0]         count;

    // --------------------------------------------------------------------
    // Write / read permission logic
    // --------------------------------------------------------------------
    logic                     write_ok, read_ok;

    always_comb begin
        write_ok = wr_en && !full;   // write only when not full
        read_ok  = rd_en && !empty;  // read only when not empty
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            count    <= '0;
            rd_data  <= 8'd0;
        end else begin
            // write operation
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 1'b1;
            end

            // read operation
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // update element count
            count <= count + (write_ok ? 1'b1 : 1'b0)
                           - (read_ok  ? 1'b1 : 1'b0);
        end
    end

    // --------------------------------------------------------------------
    // Status flags
    // --------------------------------------------------------------------
    assign empty = (count == 0);
    assign full  = (count == DEPTH);
endmodule
