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

    // ---------------------------------------------------------------------
    // Internal storage
    // ---------------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑depth FIFO memory
    logic [1:0] wr_ptr;             // write pointer (0‑3)
    logic [1:0] rd_ptr;             // read  pointer (0‑3)
    logic [2:0] cnt;                // number of items stored (0‑4)

    // ---------------------------------------------------------------------
    // Combinational control signals
    // ---------------------------------------------------------------------
    logic write_accept;
    logic read_accept;
    logic [2:0] cnt_next;

    always_comb begin
        write_accept = wr_en && (cnt != 3'd4); // accept only if not full
        read_accept  = rd_en && (cnt != 3'd0); // accept only if not empty
        cnt_next      = cnt + (write_accept ? 3'd1 : 3'd0)
                               - (read_accept  ? 3'd1 : 3'd0);
    end

    // ---------------------------------------------------------------------
    // Sequential logic
    // ---------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous active‑low reset
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data into FIFO
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 1'b1;
            end

            // Read data from FIFO
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 1'b1;
            end

            // Update count and status flags
            cnt   <= cnt_next;
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
