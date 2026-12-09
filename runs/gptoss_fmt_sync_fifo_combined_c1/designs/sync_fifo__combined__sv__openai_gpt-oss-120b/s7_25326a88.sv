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
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt;          // 0..4

    // combinational control signals
    logic       wr_accept;
    logic       rd_accept;
    logic [2:0] cnt_next;

    // ------------------------------------------------------------
    // Control logic (combinational)
    // ------------------------------------------------------------
    always_comb begin
        wr_accept = wr_en && !full;
        rd_accept = rd_en && !empty;

        cnt_next = cnt;
        if (wr_accept) cnt_next = cnt_next + 1;
        if (rd_accept) cnt_next = cnt_next - 1;
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write data
            if (wr_accept) mem[wr_ptr] <= wr_data;

            // read data
            if (rd_accept) rd_data <= mem[rd_ptr];

            // pointer updates
            if (wr_accept) wr_ptr <= wr_ptr + 1;
            if (rd_accept) rd_ptr <= rd_ptr + 1;

            // count and flag updates
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
