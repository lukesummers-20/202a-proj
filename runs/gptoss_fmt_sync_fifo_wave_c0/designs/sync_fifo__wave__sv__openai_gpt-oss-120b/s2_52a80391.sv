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

    // FIFO parameters
    localparam int DEPTH = 4;
    localparam int PTR_W = 2; // log2(DEPTH)

    // Memory
    logic [7:0] mem [DEPTH-1:0];

    // Pointers and count
    logic [PTR_W-1:0] head;   // read pointer
    logic [PTR_W-1:0] tail;   // write pointer
    logic [$clog2(DEPTH+1)-1:0] cnt; // 0..DEPTH

    // Internal enable signals
    logic write_ok;
    logic read_ok;

    // Combinational logic for enables and status flags
    always_comb begin
        write_ok = wr_en && !full;
        read_ok  = rd_en && !empty;

        full  = (cnt == DEPTH);
        empty = (cnt == 0);
    end

    // Sequential logic: pointers, count, memory write, read data
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            head      <= '0;
            tail      <= '0;
            cnt       <= '0;
            rd_data   <= 8'd0;
        end else begin
            // Write operation
            if (write_ok) begin
                mem[tail] <= wr_data;
                tail      <= tail + 1'b1;
            end

            // Read operation
            if (read_ok) begin
                rd_data <= mem[head];
                head    <= head + 1'b1;
            end

            // Update count
            cnt <= cnt + write_ok - read_ok;
        end
    end

endmodule
