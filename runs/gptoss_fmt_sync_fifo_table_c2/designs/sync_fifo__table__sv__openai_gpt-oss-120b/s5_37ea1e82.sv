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
    // Local parameters
    // ------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W  = $clog2(DEPTH); // 2 bits

    // ------------------------------------------------------------------
    // FIFO storage
    // ------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // ------------------------------------------------------------------
    // Pointers and counter
    // ------------------------------------------------------------------
    logic [PTR_W-1:0] wr_ptr, rd_ptr;   // write and read pointers
    logic [$clog2(DEPTH+1)-1:0] cnt;    // 0..4 items

    // ------------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------------
    logic write_accept;
    logic read_accept;

    // ------------------------------------------------------------------
    // Combinational logic
    // ------------------------------------------------------------------
    always_comb begin
        // default (no change)
        write_accept = 1'b0;
        read_accept  = 1'b0;

        // Determine acceptance based on current status
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
    end

    // Next-state combinational calculations
    logic [$clog2(DEPTH+1)-1:0] cnt_next;
    logic [PTR_W-1:0]           wr_ptr_next, rd_ptr_next;
    logic [7:0]                rd_data_next;

    always_comb begin
        // Count update
        cnt_next = cnt + (write_accept ? 1'b1 : 1'b0) - (read_accept ? 1'b1 : 1'b0);

        // Pointer updates
        wr_ptr_next = write_accept ? (wr_ptr + 1'b1) : wr_ptr;
        rd_ptr_next = read_accept  ? (rd_ptr + 1'b1) : rd_ptr;

        // Read data update
        if (read_accept)
            rd_data_next = mem[rd_ptr];
        else
            rd_data_next = rd_data; // hold previous value
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            cnt      <= '0;
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Update FIFO storage on write acceptance
            if (write_accept)
                mem[wr_ptr] <= wr_data;

            // Register next state
            cnt    <= cnt_next;
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            rd_data<= rd_data_next;

            // Status flags (registered)
            full  <= (cnt_next == DEPTH);
            empty <= (cnt_next == 0);
        end
    end

endmodule
