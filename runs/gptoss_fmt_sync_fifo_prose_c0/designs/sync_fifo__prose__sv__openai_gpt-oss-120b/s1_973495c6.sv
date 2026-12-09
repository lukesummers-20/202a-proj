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

    // Memory storage
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wptr, rptr;          // 2‑bit pointers (mod‑4)
    logic [2:0] cnt;                 // 0..4 items

    // Accepted operations
    logic write_accepted, read_accepted;
    logic [2:0] cnt_next;

    // -------------------------------------------------
    // Combinational logic: decide accepted ops and next count
    // -------------------------------------------------
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // Default next count is current count
        cnt_next = cnt;
        case ({write_accepted, read_accepted})
            2'b10: cnt_next = cnt + 1'b1; // write only
            2'b01: cnt_next = cnt - 1'b1; // read only
            // 2'b11 or 2'b00 -> count unchanged
        endcase
    end

    // -------------------------------------------------
    // Sequential logic: memory, pointers, count, flags, rd_data
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wptr    <= 2'd0;
            rptr    <= 2'd0;
            cnt     <= 3'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // Write operation
            if (write_accepted) begin
                mem[wptr] <= wr_data;
                wptr      <= wptr + 2'd1;
            end

            // Read operation
            if (read_accepted) begin
                rd_data <= mem[rptr];
                rptr    <= rptr + 2'd1;
            end

            // Update count and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
