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
    // Memory storage for 4 items of 8 bits
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wr_ptr, rd_ptr;   // 2‑bit pointers (0‑3)
    logic [2:0] cnt;              // 0‑4 items stored

    // Combinational next‑state logic
    logic write_accepted, read_accepted;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] cnt_next;

    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // Default: hold current values
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        cnt_next    = cnt;

        if (write_accepted) begin
            wr_ptr_next = wr_ptr + 2'd1;
            cnt_next    = cnt_next + 3'd1;
        end
        if (read_accepted) begin
            rd_ptr_next = rd_ptr + 2'd1;
            cnt_next    = cnt_next - 3'd1;
        end
    end

    // Sequential logic (registered state)
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            cnt     <= 3'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // Write data if accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data if accepted
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Update status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
