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
    // depth = 4, width = 8
    logic [7:0] mem [0:3];

    // pointers and counter
    logic [1:0] wptr, rptr;          // write and read pointers
    logic [2:0] cnt;                 // number of stored items (0..4)

    // next‑state combinational values
    logic [1:0] wptr_next, rptr_next;
    logic [2:0] cnt_next;

    // acceptance flags
    logic write_accept, read_accept;

    // -----------------------------------------------------------------
    // combinational logic: decide accepted operations and next state
    // -----------------------------------------------------------------
    always_comb begin
        // default: hold current state
        wptr_next = wptr;
        rptr_next = rptr;
        cnt_next  = cnt;

        // flags (use current count to evaluate fullness/emptiness)
        write_accept = wr_en && (cnt != 3'd4); // not full
        read_accept  = rd_en && (cnt != 3'd0); // not empty

        // update pointers if operation accepted
        if (write_accept) wptr_next = wptr + 2'd1;
        if (read_accept)  rptr_next = rptr + 2'd1;

        // update count (write adds 1, read subtracts 1)
        cnt_next = cnt + (write_accept ? 3'd1 : 3'd0)
                        - (read_accept  ? 3'd1 : 3'd0);
    end

    // -----------------------------------------------------------------
    // sequential logic: registers, memory write, data output
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wptr      <= 2'd0;
            rptr      <= 2'd0;
            cnt       <= 3'd0;
            full      <= 1'b0;
            empty     <= 1'b1;
            rd_data   <= 8'd0;
        end else begin
            // advance pointers and counter
            wptr  <= wptr_next;
            rptr  <= rptr_next;
            cnt   <= cnt_next;

            // update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);

            // memory write (old wptr location)
            if (write_accept) mem[wptr] <= wr_data;

            // read data register (old rptr location)
            if (read_accept)  rd_data <= mem[rptr];
            // otherwise rd_data holds its previous value
        end
    end
endmodule
