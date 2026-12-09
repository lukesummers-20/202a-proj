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
    localparam int PTR_W   = $clog2(DEPTH); // 2 bits

    // --------------------------------------------------------------------
    // Types
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE = 2'b00
    } state_t; // placeholder – not used in this simple FIFO

    // --------------------------------------------------------------------
    // Registers / Memory
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];   // storage
    logic [PTR_W-1:0]         wr_ptr, rd_ptr;    // write/read pointers
    logic [$clog2(DEPTH+1)-1:0] cnt;             // item count (0..DEPTH)

    // --------------------------------------------------------------------
    // Combinational next‑state logic
    // --------------------------------------------------------------------
    logic [$clog2(DEPTH+1)-1:0] cnt_next;
    always_comb begin
        cnt_next = cnt;
        if (wr_en && !full) cnt_next = cnt_next + 1'b1;
        if (rd_en && !empty) cnt_next = cnt_next - 1'b1;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= '0;
            rd_ptr   <= '0;
            cnt      <= '0;
            rd_data  <= '0;
        end else begin
            // Write side
            if (wr_en && !full) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read side
            if (rd_en && !empty) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Count update
            cnt <= cnt_next;
        end
    end

    // --------------------------------------------------------------------
    // Output flags
    // --------------------------------------------------------------------
    always_comb begin
        full  = (cnt == DEPTH);
        empty = (cnt == 0);
    end

endmodule
