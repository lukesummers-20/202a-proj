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

    // FIFO parameters
    localparam DEPTH = 4;
    localparam PTR_W = 2;   // log2(DEPTH)

    // Memory array
    logic [7:0] mem [0:DEPTH-1];

    // Pointers and counter
    logic [PTR_W-1:0] wr_ptr;
    logic [PTR_W-1:0] rd_ptr;
    logic [2:0]       cnt;      // can hold values 0..4

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
        end else begin
            // ---------- Write side ----------
            if (wr_en && !full) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 1'b1;
            end

            // ---------- Read side ----------
            if (rd_en && !empty) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // ---------- Counter update ----------
            // Determine net change: +1 for write only, -1 for read only, 0 otherwise
            unique case ({wr_en && !full, rd_en && !empty})
                2'b10: cnt <= cnt + 1'b1; // write only
                2'b01: cnt <= cnt - 1'b1; // read only
                // 2'b11 or 2'b00 keep count unchanged
                default: cnt <= cnt;
            endcase
        end
    end

    // ------------------------------------------------------------------------
    // Status flags (registered by virtue of being driven from cnt)
    // ------------------------------------------------------------------------
    assign full  = (cnt == 3'd4);
    assign empty = (cnt == 3'd0);

endmodule
