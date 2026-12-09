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

    // --------------------------------------------------------------------
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH        = 4;
    localparam int PTR_W        = $clog2(DEPTH); // 2 bits

    // --------------------------------------------------------------------
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];
    logic [PTR_W-1:0]         wr_ptr, rd_ptr;   // write and read pointers
    logic [$clog2(DEPTH+1)-1:0] cnt;            // 0 .. DEPTH

    // --------------------------------------------------------------------
    // Effective enables (ignore when FIFO is full/empty)
    // --------------------------------------------------------------------
    logic wr_eff, rd_eff;
    assign wr_eff = wr_en && !full;
    assign rd_eff = rd_en && !empty;

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    // --------------------------------------------------------------------
    logic [PTR_W-1:0]         wr_ptr_n, rd_ptr_n;
    logic [$clog2(DEPTH+1)-1:0] cnt_n;

    always_comb begin
        // default: hold current values
        wr_ptr_n = wr_ptr;
        rd_ptr_n = rd_ptr;
        cnt_n    = cnt;

        // write side
        if (wr_eff) begin
            wr_ptr_n = wr_ptr + 1'b1;
            cnt_n    = cnt_n + 1'b1;
        end

        // read side
        if (rd_eff) begin
            rd_ptr_n = rd_ptr + 1'b1;
            cnt_n    = cnt_n - 1'b1;
        end
    end

    // --------------------------------------------------------------------
    // Sequential logic: pointers, counter, memory write, rd_data register
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            cnt      <= '0;
            rd_data  <= '0;
        end else begin
            // write to memory
            if (wr_eff) begin
                mem[wr_ptr] <= wr_data;
            end

            // read from memory (capture when read is effective)
            if (rd_eff) begin
                rd_data <= mem[rd_ptr];
            end

            // update pointers and counter
            wr_ptr <= wr_ptr_n;
            rd_ptr <= rd_ptr_n;
            cnt    <= cnt_n;
        end
    end

    // --------------------------------------------------------------------
    // Status outputs
    // --------------------------------------------------------------------
    assign empty = (cnt == 0);
    assign full  = (cnt == DEPTH);

endmodule
