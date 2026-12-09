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

    // Memory for 4 entries
    logic [7:0] mem [0:3];

    // Pointers
    logic [1:0] rd_ptr;
    logic [1:0] wr_ptr;

    // Item count (0..4)
    logic [2:0] cnt;   // 3 bits enough for values 0‑4

    // Next‑state combinational logic
    logic       wr_req;
    logic       rd_req;
    logic [1:0] rd_ptr_n;
    logic [1:0] wr_ptr_n;
    logic [2:0] cnt_n;
    logic [7:0] rd_data_n;
    logic       full_n;
    logic       empty_n;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // default: hold current state
        rd_ptr_n   = rd_ptr;
        wr_ptr_n   = wr_ptr;
        cnt_n      = cnt;
        rd_data_n  = rd_data;
        full_n     = full;
        empty_n    = empty;

        // Determine whether a write or read is accepted
        wr_req = wr_en && !full;
        rd_req = rd_en && !empty;

        // Write pointer advancement and memory write (memory update done in sequential block)
        if (wr_req) begin
            wr_ptr_n = wr_ptr + 2'b01;
        end

        // Read pointer advancement and output data
        if (rd_req) begin
            rd_ptr_n  = rd_ptr + 2'b01;
            rd_data_n = mem[rd_ptr];   // value read from the current read pointer
        end

        // Update count
        cnt_n = cnt + (wr_req ? 3'd1 : 3'd0) - (rd_req ? 3'd1 : 3'd0);

        // Update status flags
        full_n  = (cnt_n == 3'd4);
        empty_n = (cnt_n == 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr   <= 2'b00;
            wr_ptr   <= 2'b00;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // State registers
            rd_ptr  <= rd_ptr_n;
            wr_ptr  <= wr_ptr_n;
            cnt     <= cnt_n;
            rd_data <= rd_data_n;
            full    <= full_n;
            empty   <= empty_n;

            // Memory write (if accepted)
            if (wr_req) begin
                mem[wr_ptr] <= wr_data;
            end
        end
    end

endmodule
