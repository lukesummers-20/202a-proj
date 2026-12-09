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

    // -----------------------------------------------------------------
    // internal storage
    // -----------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑element FIFO storage
    logic [1:0] wr_ptr, rd_ptr;      // write and read pointers (mod‑4)
    logic [2:0] count;              // number of items stored (0‑4)

    // -----------------------------------------------------------------
    // combinational status flags
    // -----------------------------------------------------------------
    assign full  = (count == 3'd4);
    assign empty = (count == 3'd0);

    // -----------------------------------------------------------------
    // sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            rd_data  <= 8'd0;
        end else begin
            // effective enables (write ignored when full, read ignored when empty)
            logic wr_eff, rd_eff;
            wr_eff = wr_en && !full;
            rd_eff = rd_en && !empty;

            // write data
            if (wr_eff) begin
                mem[wr_ptr] <= wr_data;
            end

            // capture read data
            if (rd_eff) begin
                rd_data <= mem[rd_ptr];
            end

            // update pointers
            if (wr_eff) wr_ptr <= wr_ptr + 2'd1;
            if (rd_eff) rd_ptr <= rd_ptr + 2'd1;

            // update count (add write, subtract read)
            count <= count + (wr_eff ? 3'd1 : 3'd0) - (rd_eff ? 3'd1 : 3'd0);
        end
    end

endmodule
