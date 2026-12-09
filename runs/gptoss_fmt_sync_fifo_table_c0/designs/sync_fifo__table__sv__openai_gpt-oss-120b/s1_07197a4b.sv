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
    localparam int DEPTH      = 4;
    localparam int ADDR_W     = $clog2(DEPTH);          // 2 bits
    localparam int COUNT_W    = $clog2(DEPTH+1);        // 3 bits (0..4)

    // ------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------
    logic [7:0]                 mem [0:DEPTH-1];
    logic [ADDR_W-1:0]          rd_ptr;
    logic [ADDR_W-1:0]          wr_ptr;
    logic [COUNT_W-1:0]         count;      // number of stored items (0..4)

    // ------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------
    logic                       write_acc;
    logic                       read_acc;

    // ------------------------------------------------------------
    // Next‑state combinational logic
    // ------------------------------------------------------------
    logic [ADDR_W-1:0]          next_wr_ptr;
    logic [ADDR_W-1:0]          next_rd_ptr;
    logic [COUNT_W-1:0]         next_count;

    always_comb begin
        // acceptance conditions
        write_acc = wr_en && (count != DEPTH);
        read_acc  = rd_en && (count != 0);

        // default next values (hold current state)
        next_wr_ptr = wr_ptr;
        next_rd_ptr = rd_ptr;
        next_count  = count;

        // pointer updates
        if (write_acc) next_wr_ptr = wr_ptr + 1'b1;
        if (read_acc)  next_rd_ptr = rd_ptr + 1'b1;

        // count update
        case ({write_acc, read_acc})
            2'b01: next_count = count - 1'b1; // read only
            2'b10: next_count = count + 1'b1; // write only
            default: next_count = count;     // none or both
        endcase
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            count    <= '0;
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            rd_data  <= '0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write data into FIFO (if accepted)
            if (write_acc) mem[wr_ptr] <= wr_data;

            // capture data from FIFO on read (if accepted)
            if (read_acc) rd_data <= mem[rd_ptr];

            // update state registers
            count  <= next_count;
            wr_ptr <= next_wr_ptr;
            rd_ptr <= next_rd_ptr;

            // update status flags (registered)
            full  <= (next_count == DEPTH);
            empty <= (next_count == 0);
        end
    end
endmodule
