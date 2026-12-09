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
    localparam int PTR_W = 2;   // log2(DEPTH)

    // --------------------------------------------------------------------
    // FIFO storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    // Pointers and counter
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] rd_ptr;
    logic [PTR_W-1:0] wr_ptr;
    logic [$clog2(DEPTH+1)-1:0] count; // can hold values 0..DEPTH

    // --------------------------------------------------------------------
    // Handshaking signals
    // --------------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;

    // --------------------------------------------------------------------
    // Combinational logic for acceptance
    // --------------------------------------------------------------------
    assign write_accepted = wr_en && !full;
    assign read_accepted  = rd_en && !empty;

    // --------------------------------------------------------------------
    // Sequential logic: pointer & counter update, memory write, read data
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            count    <= '0;
            rd_data  <= '0;
        end else begin
            // Write data if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Capture read data if accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (write_accepted) begin
                wr_ptr <= wr_ptr + 1'b1;
            end
            if (read_accepted) begin
                rd_ptr <= rd_ptr + 1'b1;
            end

            // Update count
            count <= count + write_accepted - read_accepted;
        end
    end

    // --------------------------------------------------------------------
    // Status flags
    // --------------------------------------------------------------------
    assign full  = (count == DEPTH);
    assign empty = (count == 0);

endmodule
