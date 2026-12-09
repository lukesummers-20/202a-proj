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

    // -------------------------------------------------
    // Parameters
    // -------------------------------------------------
    localparam int DEPTH   = 4;
    localparam int ADDR_W  = $clog2(DEPTH);   // 2 bits for address

    // -------------------------------------------------
    // Storage
    // -------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // -------------------------------------------------
    // Pointers and count
    // -------------------------------------------------
    logic [ADDR_W-1:0] wr_ptr, rd_ptr;   // write and read pointers
    logic [2:0]        count;            // number of stored items (0..4)

    // -------------------------------------------------
    // Acceptance signals
    // -------------------------------------------------
    logic wr_accept, rd_accept;

    assign wr_accept = wr_en && !full;   // write only if not full
    assign rd_accept = rd_en && !empty;  // read only if not empty

    // -------------------------------------------------
    // Next‑state combinational logic
    // -------------------------------------------------
    logic [ADDR_W-1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0]        count_next;
    logic              full_next, empty_next;

    assign wr_ptr_next = wr_ptr + wr_accept;
    assign rd_ptr_next = rd_ptr + rd_accept;

    assign count_next = count
                      + (wr_accept ? 3'd1 : 3'd0)
                      - (rd_accept ? 3'd1 : 3'd0);

    assign full_next  = (count_next == 3'd4);
    assign empty_next = (count_next == 3'd0);

    // -------------------------------------------------
    // Sequential logic
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset to empty FIFO
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // update pointers
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;

            // update count and flags
            count <= count_next;
            full  <= full_next;
            empty <= empty_next;

            // write memory when accepted
            if (wr_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // capture read data when accepted
            if (rd_accept) begin
                rd_data <= mem[rd_ptr];
            end
        end
    end

endmodule
