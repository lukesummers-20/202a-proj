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

    // ------------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2;   // log2(DEPTH)

    // ------------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // ------------------------------------------------------------------
    // Pointers and count
    // ------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] count; // needs to count 0..DEPTH

    // ------------------------------------------------------------------
    // Handshake signals
    // ------------------------------------------------------------------
    logic write_ack, read_ack;

    assign write_ack = wr_en && !full;
    assign read_ack  = rd_en && !empty;

    // ------------------------------------------------------------------
    // Next‑state combinatorial logic
    // ------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr_next, rd_ptr_next;
    logic [$clog2(DEPTH+1)-1:0] count_next;

    always_comb begin
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        count_next  = count;

        if (write_ack) begin
            wr_ptr_next = wr_ptr + 1'b1;
            count_next  = count_next + 1'b1;
        end
        if (read_ack) begin
            rd_ptr_next = rd_ptr + 1'b1;
            count_next  = count_next - 1'b1;
        end
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= '0;
            rd_data  <= '0;
        end else begin
            // write data
            if (write_ack)
                mem[wr_ptr] <= wr_data;

            // read data
            if (read_ack)
                rd_data <= mem[rd_ptr];

            // update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            count  <= count_next;
        end
    end

    // ------------------------------------------------------------------
    // Status flags
    // ------------------------------------------------------------------
    assign full  = (count == DEPTH);
    assign empty = (count == 0);

endmodule
