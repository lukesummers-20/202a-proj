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
    localparam int DEPTH    = 4;
    localparam int ADDR_W   = $clog2(DEPTH); // 2 bits

    // ------------------------------------------------------------
    // FIFO storage
    // ------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];
    logic [ADDR_W-1:0]        wr_ptr, rd_ptr;
    logic [2:0]                count;           // 0 .. DEPTH

    // ------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------
    logic                      write_allowed;
    logic                      read_allowed;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        write_allowed = wr_en && !full;
        read_allowed  = rd_en && !empty;
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr      <= '0;
            rd_ptr      <= '0;
            count       <= '0;
            rd_data     <= 8'b0;
        end else begin
            // Write data into FIFO
            if (write_allowed) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data from FIFO
            if (read_allowed) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers
            if (write_allowed) wr_ptr <= wr_ptr + 1'b1;
            if (read_allowed)  rd_ptr <= rd_ptr + 1'b1;

            // Update count
            case ({write_allowed, read_allowed})
                2'b00: count <= count;                         // no change
                2'b01: count <= count - 1'b1;                  // read only
                2'b10: count <= count + 1'b1;                  // write only
                2'b11: count <= count; // simultaneous read/write when not full (net zero)
                default: count <= count;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Output status flags
    // ------------------------------------------------------------
    assign empty = (count == 3'd0);
    assign full  = (count == 3'd4);

endmodule
