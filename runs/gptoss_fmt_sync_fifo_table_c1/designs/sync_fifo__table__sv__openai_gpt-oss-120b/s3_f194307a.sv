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
    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam DEPTH = 4;
    localparam PTR_W = 2;               // log2(DEPTH)

    // ------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // ------------------------------------------------------------
    // Pointers and count
    // ------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [2:0]       cnt;      // holds values 0..4

    // ------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------
    logic wr_allowed, rd_allowed;
    logic [2:0] cnt_next;

    // ------------------------------------------------------------
    // Combinational logic
    // ------------------------------------------------------------
    always_comb begin
        wr_allowed = wr_en && !full;   // write only if not full
        rd_allowed = rd_en && !empty;  // read only if not empty
        cnt_next   = cnt + (wr_allowed ? 3'd1 : 3'd0)
                           - (rd_allowed ? 3'd1 : 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data
            if (wr_allowed) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1; // wraps automatically (2 bits)
            end

            // Read data
            if (rd_allowed) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1; // wraps automatically (2 bits)
            end

            // Update count
            cnt   <= cnt_next;

            // Update status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
