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

    // Memory for 4 entries of 8 bits
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] wr_ptr, rd_ptr;      // write and read pointers (0‑3)
    logic [2:0] cnt;                 // number of stored items (0‑4)

    // Effective operations
    logic       wr_accept, rd_accept;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] cnt_next;

    // ------------------------------------------------------------
    // Combinational logic for next state calculations
    // ------------------------------------------------------------
    always_comb begin
        wr_accept   = wr_en && !full;
        rd_accept   = rd_en && !empty;

        // Next pointers (modulo 4)
        wr_ptr_next = wr_ptr + (wr_accept ? 2'd1 : 2'd0);
        rd_ptr_next = rd_ptr + (rd_accept ? 2'd1 : 2'd0);

        // Next count
        cnt_next = cnt + (wr_accept ? 3'd1 : 3'd0) - (rd_accept ? 3'd1 : 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            cnt    <= 3'd0;
            rd_data<= 8'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
        end else begin
            // Write data if write is accepted
            if (wr_accept)
                mem[wr_ptr] <= wr_data;

            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Register read data when a read is accepted
            if (rd_accept)
                rd_data <= mem[rd_ptr];   // old rd_ptr value

            // Update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
