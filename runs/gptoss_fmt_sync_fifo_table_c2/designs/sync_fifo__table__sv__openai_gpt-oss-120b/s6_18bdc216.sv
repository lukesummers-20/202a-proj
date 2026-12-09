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
    // storage
    logic [7:0] mem [0:3];

    // pointers and count
    logic [1:0] rd_ptr, wr_ptr;
    logic [2:0] cnt;               // 0..4

    // combinational control signals
    logic       write_accept, read_accept;
    logic [2:0] cnt_next;

    // current status flags derived from count
    logic full_cur, empty_cur;
    assign full_cur  = (cnt == 3'd4);
    assign empty_cur = (cnt == 3'd0);

    // acceptance logic
    assign write_accept = wr_en && !full_cur;
    assign read_accept  = rd_en && !empty_cur;

    // next count calculation
    always_comb begin
        cnt_next = cnt;
        if (write_accept) cnt_next = cnt_next + 3'd1;
        if (read_accept)  cnt_next = cnt_next - 3'd1;
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory
            if (write_accept) mem[wr_ptr] <= wr_data;

            // capture read data
            if (read_accept) rd_data <= mem[rd_ptr];

            // update pointers
            if (write_accept) wr_ptr <= wr_ptr + 2'd1;
            if (read_accept)  rd_ptr <= rd_ptr + 2'd1;

            // update count and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
