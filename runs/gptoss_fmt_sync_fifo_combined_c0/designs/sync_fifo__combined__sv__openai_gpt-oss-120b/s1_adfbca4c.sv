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

    // memory storage
    logic [7:0] mem [0:3];

    // pointers and count
    logic [1:0] rptr, wptr;
    logic [2:0] count;          // 0 .. 4

    // acceptance signals
    logic write_accept;
    logic read_accept;

    // combinational logic for acceptance and next count
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
    end

    logic [2:0] count_next;
    always_comb begin
        count_next = count
                     + (write_accept ? 3'd1 : 3'd0)
                     - (read_accept  ? 3'd1 : 3'd0);
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rptr   <= 2'd0;
            wptr   <= 2'd0;
            count  <= 3'd0;
            rd_data <= 8'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
        end else begin
            // write operation
            if (write_accept) begin
                mem[wptr] <= wr_data;
                wptr      <= wptr + 2'd1;
            end

            // read operation
            if (read_accept) begin
                rd_data <= mem[rptr];
                rptr    <= rptr + 2'd1;
            end

            // update count and flags
            count <= count_next;
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end

endmodule
