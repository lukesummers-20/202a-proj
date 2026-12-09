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
    // Parameter and type definitions
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH);          // 2 bits
    localparam int CNT_W = $clog2(DEPTH+1);        // 3 bits (0..4)

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    // Pointers and counter
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] rd_ptr, wr_ptr;
    logic [CNT_W-1:0] cnt;

    // --------------------------------------------------------------------
    // Acceptance signals (combinational)
    // --------------------------------------------------------------------
    logic wr_accept;
    logic rd_accept;

    always_comb begin
        wr_accept = wr_en && !full;
        rd_accept = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            rd_ptr   <= '0;
            wr_ptr   <= '0;
            cnt      <= '0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write operation
            if (wr_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1; // wrap automatically (2‑bit width)
            end

            // Read operation (capture data before pointer moves)
            if (rd_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1; // wrap automatically
            end

            // Counter update
            cnt <= cnt + ({CNT_W{1'b0}} + (wr_accept ? 1'b1 : 1'b0))
                         - ({CNT_W{1'b0}} + (rd_accept ? 1'b1 : 1'b0));

            // Flags
            full  <= ((cnt + 3'(wr_accept) - 3'(rd_accept)) == DEPTH);
            empty <= ((cnt + 3'(wr_accept) - 3'(rd_accept)) == 0);
        end
    end

endmodule
