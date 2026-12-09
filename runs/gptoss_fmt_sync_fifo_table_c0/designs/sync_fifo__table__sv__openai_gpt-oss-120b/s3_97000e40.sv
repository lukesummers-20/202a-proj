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
    // Internal storage and pointers
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑deep FIFO storage
    logic [1:0] rd_ptr, wr_ptr;     // read and write pointers (mod‑4)
    logic [2:0] count;              // number of items in FIFO (0..4)

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic write_accept, read_accept;
    logic [2:0] count_next;
    logic [1:0] rd_ptr_next, wr_ptr_next;

    // --------------------------------------------------------------------
    // Combinational logic: decide acceptance and next state
    // --------------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // default: hold current state
        count_next   = count;
        rd_ptr_next  = rd_ptr;
        wr_ptr_next  = wr_ptr;

        // apply write
        if (write_accept) begin
            count_next  = count_next + 1'b1;
            wr_ptr_next = wr_ptr_next + 1'b1;   // wraps automatically (2 bits)
        end

        // apply read
        if (read_accept) begin
            count_next  = count_next - 1'b1;
            rd_ptr_next = rd_ptr_next + 1'b1;   // wraps automatically
        end
    end

    // --------------------------------------------------------------------
    // Sequential logic: update registers and memory
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count   <= 3'd0;
            rd_ptr  <= 2'd0;
            wr_ptr  <= 2'd0;
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // write data into FIFO (if accepted)
            if (write_accept)
                mem[wr_ptr] <= wr_data;

            // read data from FIFO (if accepted)
            if (read_accept)
                rd_data <= mem[rd_ptr];

            // update pointers and count
            count  <= count_next;
            rd_ptr <= rd_ptr_next;
            wr_ptr <= wr_ptr_next;

            // update status flags
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end
endmodule
