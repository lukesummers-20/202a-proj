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
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑deep FIFO storage

    // Pointers and count
    logic [1:0] wr_ptr;            // write pointer (0‑3)
    logic [1:0] rd_ptr;            // read pointer (0‑3)
    logic [2:0] count;             // number of stored items (0‑4)

    // --------------------------------------------------------------------
    // Combinational decision logic
    // --------------------------------------------------------------------
    logic write_accept;
    logic read_accept;

    always_comb begin
        write_accept = wr_en && !full;
        read_accept = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Asynchronous‑active‑low reset (synchronous implementation)
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // Write operation
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // Read operation
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // Update count
            case ({write_accept, read_accept})
                2'b10: count <= count + 3'd1; // write only
                2'b01: count <= count - 3'd1; // read only
                default: count <= count;      // both or none
            endcase

            // Update status flags (reflect the new count)
            full  <= (count == 3'd4);
            empty <= (count == 3'd0);
        end
    end

endmodule
