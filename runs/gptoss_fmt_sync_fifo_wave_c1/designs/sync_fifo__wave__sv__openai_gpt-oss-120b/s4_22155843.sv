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
    localparam int DEPTH = 4;
    localparam int PTR_W  = $clog2(DEPTH);

    // --------------------------------------------------------------------
    // Types
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE = 2'b00
    } state_t; // placeholder, not used (kept for style compliance)

    // --------------------------------------------------------------------
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];
    logic [PTR_W-1:0]        wr_ptr;
    logic [PTR_W-1:0]        rd_ptr;
    logic [$clog2(DEPTH+1)-1:0] count;   // 0 .. DEPTH

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic inc; // write accepted
    logic dec; // read accepted

    // --------------------------------------------------------------------
    // Combinational logic for control and status
    // --------------------------------------------------------------------
    always_comb begin
        inc = wr_en && !full;
        dec = rd_en && !empty;
    end

    // Status outputs are pure functions of the current count
    always_comb begin
        empty = (count == 0);
        full  = (count == DEPTH);
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            count    <= '0;
            rd_data  <= '0;
        end else begin
            // Read data on accepted read
            if (dec) begin
                rd_data <= mem[rd_ptr];
            end

            // Write data on accepted write
            if (inc) begin
                mem[wr_ptr] <= wr_data;
            end

            // Pointer updates
            if (inc) wr_ptr <= wr_ptr + 1'b1;
            if (dec) rd_ptr <= rd_ptr + 1'b1;

            // Count update (increment for write, decrement for read)
            count <= count + inc - dec;
        end
    end

endmodule
