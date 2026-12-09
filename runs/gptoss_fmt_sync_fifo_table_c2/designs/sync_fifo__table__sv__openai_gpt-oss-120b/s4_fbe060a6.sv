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
    // Type definitions
    typedef struct packed {
        logic [7:0] data;
    } fifo_entry_t;

    // --------------------------------------------------------------------
    // Parameters
    localparam DEPTH = 4;
    localparam PTR_W = $clog2(DEPTH);   // 2 bits

    // --------------------------------------------------------------------
    // Storage
    fifo_entry_t fifo_mem [DEPTH];

    // Pointers and counter
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [2:0]       count;          // can count 0..4

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    logic               wr_accept, rd_accept;
    logic [PTR_W-1:0]   wr_ptr_n, rd_ptr_n;
    logic [2:0]         count_n;
    logic [7:0]         rd_data_n;
    logic               full_n, empty_n;

    always_comb begin
        // defaults
        wr_accept = wr_en && (count != DEPTH);
        rd_accept = rd_en && (count != 0);

        wr_ptr_n = wr_ptr;
        rd_ptr_n = rd_ptr;
        count_n  = count;
        rd_data_n = rd_data;   // hold old value if no read

        // write side
        if (wr_accept) begin
            count_n  = count_n + 1;
            wr_ptr_n = wr_ptr_n + 1;
        end

        // read side
        if (rd_accept) begin
            count_n   = count_n - 1;
            rd_ptr_n  = rd_ptr_n + 1;
            rd_data_n = fifo_mem[rd_ptr].data; // oldest item
        end

        // status flags for next state
        full_n  = (count_n == DEPTH);
        empty_n = (count_n == 0);
    end

    // --------------------------------------------------------------------
    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count   <= 3'd0;
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            count   <= count_n;
            wr_ptr  <= wr_ptr_n;
            rd_ptr  <= rd_ptr_n;
            rd_data <= rd_data_n;
            full    <= full_n;
            empty   <= empty_n;

            // write data into memory when accepted
            if (wr_accept) begin
                fifo_mem[wr_ptr].data <= wr_data;
            end
        end
    end

endmodule
