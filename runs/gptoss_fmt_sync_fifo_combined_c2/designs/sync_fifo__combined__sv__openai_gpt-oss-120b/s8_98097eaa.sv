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
    // Internal storage: 4 × 8‑bit words
    // ------------------------------------------------------------
    logic [7:0] mem [0:3];

    // Pointers (modulo 4) and item count
    logic [1:0] wr_ptr;   // points to next write location
    logic [1:0] rd_ptr;   // points to next read location
    logic [2:0] cnt;      // number of stored items (0..4)

    // Acceptance signals
    logic       wr_accept;
    logic       rd_accept;
    logic [2:0] cnt_next;

    // ------------------------------------------------------------
    // Combinational logic: decide whether write/read are accepted
    // and calculate next count
    // ------------------------------------------------------------
    always_comb begin
        wr_accept = wr_en && !full;
        rd_accept = rd_en && !empty;
        cnt_next  = cnt + (wr_accept ? 3'd1 : 3'd0)
                         - (rd_accept ? 3'd1 : 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            rd_data <= 8'd0;
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            cnt     <= 3'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // Write data if accepted
            if (wr_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Capture read data if accepted
            if (rd_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (wr_accept) wr_ptr <= wr_ptr + 2'd1;
            if (rd_accept) rd_ptr <= rd_ptr + 2'd1;

            // Update count and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
