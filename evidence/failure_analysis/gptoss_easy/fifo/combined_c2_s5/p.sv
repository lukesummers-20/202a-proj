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

    // ------------------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑deep FIFO storage
    logic [1:0] wr_ptr;            // write pointer (0‑3)
    logic [1:0] rd_ptr;            // read pointer  (0‑3)
    logic [2:0] count;             // number of items stored (0‑4)

    // ------------------------------------------------------------------------
    // Combinational control signals
    // ------------------------------------------------------------------------
    logic write_accept;
    logic read_accept;

    always_comb begin
        write_accept = wr_en && !full;   // write only when not full
        read_accept  = rd_en && !empty;  // read  only when not empty
    end

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous active‑low reset
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // ----- Write side -----
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1; // wrap automatically (2‑bit overflow)
            end

            // ----- Read side -----
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // ----- Item count update -----
            // Count changes only when exactly one of write/read is accepted
            case ({write_accept, read_accept})
                2'b10: count <= count + 3'd1; // write only
                2'b01: count <= count - 3'd1; // read only
                default: count <= count;     // both or none: no change
            endcase

            // ----- Flags (registered) -----
            full  <= ((count + 3'(write_accept) - 3'(read_accept)) == 3'd4);
            empty <= ((count + 3'(write_accept) - 3'(read_accept)) == 3'd0);
        end
    end

endmodule
