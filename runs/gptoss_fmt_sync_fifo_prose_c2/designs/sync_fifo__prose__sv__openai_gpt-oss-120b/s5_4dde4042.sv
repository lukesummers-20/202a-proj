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
    localparam DEPTH = 4;
    localparam PTR_W = $clog2(DEPTH); // 2 bits

    // --------------------------------------------------------------------
    // Memory
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    // Pointers and count
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;
    logic [2:0]       cnt;          // 0 .. 4

    // --------------------------------------------------------------------
    // Next‑state combinational logic
    // --------------------------------------------------------------------
    logic write_accept, read_accept;
    logic [PTR_W-1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0]       cnt_next;
    logic [7:0]       rd_data_next;

    always_comb begin
        // Default: no operation
        write_accept = 1'b0;
        read_accept  = 1'b0;
        wr_ptr_next  = wr_ptr;
        rd_ptr_next  = rd_ptr;
        cnt_next     = cnt;
        rd_data_next = rd_data;

        // Determine acceptance
        if (wr_en && !full)  write_accept = 1'b1;
        if (rd_en && !empty) read_accept  = 1'b1;

        // Pointer updates
        if (write_accept) wr_ptr_next = wr_ptr + 1'b1;
        if (read_accept)  rd_ptr_next = rd_ptr + 1'b1;

        // Count update
        case ({write_accept, read_accept})
            2'b01: cnt_next = cnt - 1'b1; // read only
            2'b10: cnt_next = cnt + 1'b1; // write only
            default: cnt_next = cnt;      // none or both
        endcase

        // Read data capture
        if (read_accept) rd_data_next = mem[rd_ptr];
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= '0;
            rd_ptr <= '0;
            cnt    <= 3'd0;
            full   <= 1'b0;
            empty  <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // Write to memory (if accepted)
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Register next state
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Flags
            full  <= (cnt_next == DEPTH);
            empty <= (cnt_next == 3'd0);

            // Output data
            rd_data <= rd_data_next;
        end
    end

endmodule
