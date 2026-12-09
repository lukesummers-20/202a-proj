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

    // memory storage
    logic [7:0] mem [0:3];

    // pointers and count
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt;          // 0 .. 4

    // combinatorial control signals
    logic wr_ok;
    logic rd_ok;
    logic [2:0] cnt_next;

    // ----------------------------------------------------------------
    // Combinational logic for next-state computation
    // ----------------------------------------------------------------
    always_comb begin
        wr_ok   = wr_en && !full;   // write accepted only when not full
        rd_ok   = rd_en && !empty;  // read accepted only when not empty

        cnt_next = cnt;
        if (wr_ok) cnt_next = cnt_next + 1'b1;
        if (rd_ok) cnt_next = cnt_next - 1'b1;
    end

    // ----------------------------------------------------------------
    // Sequential logic: registers, memory, pointers, flags, rd_data
    // ----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous active‑low reset
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory
            if (wr_ok) mem[wr_ptr] <= wr_data;

            // read data (register the value at current read pointer)
            if (rd_ok) rd_data <= mem[rd_ptr];

            // update pointers
            if (wr_ok) wr_ptr <= wr_ptr + 1'b1;
            if (rd_ok) rd_ptr <= rd_ptr + 1'b1;

            // update count and flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
