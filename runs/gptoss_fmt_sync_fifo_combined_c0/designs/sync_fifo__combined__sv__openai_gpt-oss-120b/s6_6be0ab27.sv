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
    logic [2:0] cnt;                 // 0..4

    // next‑state signals
    logic       write_accepted, read_accepted;
    logic [1:0] next_rd_ptr, next_wr_ptr;
    logic [2:0] next_cnt;
    logic       full_next, empty_next;

    // combinational next‑state logic
    always_comb begin
        // default (no change)
        write_accepted = 1'b0;
        read_accepted  = 1'b0;
        next_rd_ptr    = rd_ptr;
        next_wr_ptr    = wr_ptr;
        next_cnt       = cnt;

        // determine acceptance based on current flags
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // update write pointer and count if write accepted
        if (write_accepted) begin
            next_wr_ptr = wr_ptr + 2'b1;   // wrap automatically (2 bits)
            next_cnt    = next_cnt + 3'd1;
        end

        // update read pointer, data and count if read accepted
        if (read_accepted) begin
            next_rd_ptr = rd_ptr + 2'b1;   // wrap automatically
            next_cnt    = next_cnt - 3'd1;
        end

        // next flag values
        full_next  = (next_cnt == 3'd4);
        empty_next = (next_cnt == 3'd0);
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            rd_ptr  <= 2'b0;
            wr_ptr  <= 2'b0;
            cnt     <= 3'd0;
            rd_data <= 8'b0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // write data into memory if accepted
            if (write_accepted) mem[wr_ptr] <= wr_data;

            // capture read data if accepted
            if (read_accepted) rd_data <= mem[rd_ptr];

            // update pointers and count
            rd_ptr <= next_rd_ptr;
            wr_ptr <= next_wr_ptr;
            cnt    <= next_cnt;

            // register flags
            full  <= full_next;
            empty <= empty_next;
        end
    end

endmodule
