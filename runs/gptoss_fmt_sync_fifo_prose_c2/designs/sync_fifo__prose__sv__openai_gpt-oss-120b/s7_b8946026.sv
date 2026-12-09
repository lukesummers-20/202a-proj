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
    localparam int DEPTH   = 4;
    localparam int PTR_W   = 2;   // $clog2(DEPTH)
    localparam int CNT_W   = 3;   // enough for values 0-4

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];

    // --------------------------------------------------------------------
    // Pointers and counters
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [CNT_W-1:0] count;

    // --------------------------------------------------------------------
    // Accept flags
    // --------------------------------------------------------------------
    logic accept_write, accept_read;

    always_comb begin
        accept_write = wr_en && !full;
        accept_read  = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Next-state logic
    // --------------------------------------------------------------------
    logic [CNT_W-1:0] count_next;
    logic [PTR_W-1:0] wr_ptr_next, rd_ptr_next;

    always_comb begin
        // default: hold current state
        count_next = count;
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;

        // pointer updates
        if (accept_write) wr_ptr_next = wr_ptr + 1'b1;
        if (accept_read)  rd_ptr_next = rd_ptr + 1'b1;

        // counter updates
        if (accept_write && !accept_read)
            count_next = count + 1'b1;
        else if (!accept_write && accept_read)
            count_next = count - 1'b1;
        // if both or none, count stays the same
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    // Memory write
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // optional memory reset (all zeros)
            mem[0] <= 8'd0;
            mem[1] <= 8'd0;
            mem[2] <= 8'd0;
            mem[3] <= 8'd0;
        end else if (accept_write) begin
            mem[wr_ptr] <= wr_data;
        end
    end

    // Main registers
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= '0;
            rd_ptr  <= '0;
            count   <= '0;
            full    <= 1'b0;
            empty   <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            wr_ptr  <= wr_ptr_next;
            rd_ptr  <= rd_ptr_next;
            count   <= count_next;
            full    <= (count_next == DEPTH);
            empty   <= (count_next == 0);
            if (accept_read)
                rd_data <= mem[rd_ptr];
        end
    end

endmodule
