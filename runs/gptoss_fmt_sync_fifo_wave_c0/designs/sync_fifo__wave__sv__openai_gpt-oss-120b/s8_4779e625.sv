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
    // Types
    // --------------------------------------------------------------------
    typedef logic [7:0] data_t;

    // --------------------------------------------------------------------
    // FIFO storage (depth = 4)
    // --------------------------------------------------------------------
    data_t mem [0:3];

    // --------------------------------------------------------------------
    // Pointers and counter
    // --------------------------------------------------------------------
    logic [1:0] rd_ptr, wr_ptr;   // 2‑bit pointers (mod‑4)
    logic [2:0] cnt;              // 0‑4 items (needs 3 bits)

    // --------------------------------------------------------------------
    // Combinational control signals
    // --------------------------------------------------------------------
    logic write_accept;
    logic read_accept;

    always_comb begin
        // FIFO status
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);

        // Write is accepted only when not full
        write_accept = wr_en && !full;

        // Read is accepted only when not empty
        read_accept  = rd_en && !empty;
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_ptr      <= 2'd0;
            wr_ptr      <= 2'd0;
            cnt         <= 3'd0;
            rd_data     <= 8'd0;
        end else begin
            // Write data into FIFO
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data from FIFO
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end

            // Pointer updates
            if (write_accept) wr_ptr <= wr_ptr + 2'd1;
            if (read_accept)  rd_ptr <= rd_ptr + 2'd1;

            // Counter update
            case ({write_accept, read_accept})
                2'b10: cnt <= cnt + 3'd1; // write only
                2'b01: cnt <= cnt - 3'd1; // read only
                default: cnt <= cnt;      // both or none
            endcase
        end
    end

endmodule
