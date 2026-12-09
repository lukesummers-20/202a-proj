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
    // Memory for 4 entries of 8‑bit data
    logic [7:0] mem [0:3];

    // Pointers and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt, nxt_cnt;

    // Next‑state combinational logic
    logic inc, dec;
    logic full_n, empty_n;

    always_comb begin
        inc = wr_en && !full;   // write accepted
        dec = rd_en && !empty;  // read accepted

        nxt_cnt = cnt + inc - dec;   // count update (increment/decrement)

        full_n  = (nxt_cnt == 3'd4);
        empty_n = (nxt_cnt == 3'd0);
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            cnt    <= 3'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // Write operation (if accepted)
            if (wr_en && !full) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read operation (if accepted)
            if (rd_en && !empty) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update counter and status flags
            cnt   <= nxt_cnt;
            full  <= full_n;
            empty <= empty_n;
        end
    end
endmodule
