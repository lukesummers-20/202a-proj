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
    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam int DEPTH   = 4;
    localparam int PTR_W   = 2;               // log2(DEPTH)

    // ------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // Pointers and count
    logic [PTR_W-1:0] wptr, rptr;
    logic [PTR_W-1:0] wptr_next, rptr_next;
    logic [2:0]       cnt, cnt_next;          // can represent 0‑4

    // Control signals
    logic write_accept, read_accept;

    // ------------------------------------------------------------
    // Combinational logic: determine accept conditions and next state
    // ------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // Next write pointer
        wptr_next = wptr;
        if (write_accept) wptr_next = wptr + 1'b1;

        // Next read pointer
        rptr_next = rptr;
        if (read_accept) rptr_next = rptr + 1'b1;

        // Next count
        cnt_next = cnt;
        if (write_accept && !read_accept)       cnt_next = cnt + 1'b1;
        else if (!write_accept && read_accept)  cnt_next = cnt - 1'b1;
        // when both or none, cnt_next stays the same
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            cnt      <= 3'd0;
            wptr     <= {PTR_W{1'b0}};
            rptr     <= {PTR_W{1'b0}};
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data into memory if accepted
            if (write_accept) begin
                mem[wptr] <= wr_data;
            end

            // Read data from memory if accepted
            if (read_accept) begin
                rd_data <= mem[rptr];
            end

            // Update pointers and count
            wptr <= wptr_next;
            rptr <= rptr_next;
            cnt  <= cnt_next;

            // Update status flags (registered)
            full  <= (cnt_next == 4);
            empty <= (cnt_next == 0);
        end
    end
endmodule
