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
    // Parameters and type definitions
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2;                 // $clog2(DEPTH)

    typedef logic [PTR_W-1:0] ptr_t;
    typedef logic [$clog2(DEPTH+1)-1:0] cnt_t; // can represent 0‑4

    // --------------------------------------------------------------------
    // Registers
    // --------------------------------------------------------------------
    logic [7:0] mem [0:DEPTH-1];   // storage array
    ptr_t       wr_ptr, rd_ptr;    // write / read pointers
    cnt_t       count;            // number of stored items (0‑4)

    // --------------------------------------------------------------------
    // Combinational logic
    // --------------------------------------------------------------------
    logic write_accepted, read_accepted;
    cnt_t  count_next;

    always_comb begin
        write_accepted = wr_en && (count != cnt_t'(DEPTH)); // not full
        read_accepted  = rd_en && (count != cnt_t'(0));    // not empty

        // Compute next count (saturates naturally because of limits)
        count_next = count + (write_accepted ? cnt_t'(1) : cnt_t'(0))
                             - (read_accepted  ? cnt_t'(1) : cnt_t'(0));
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= ptr_t'(0);
            rd_ptr  <= ptr_t'(0);
            count   <= cnt_t'(0);
            rd_data <= 8'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
        end else begin
            // Write data into FIFO
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // Read data from FIFO
            if (read_accepted) begin
                rd_data <= mem[rd_ptr];
            end

            // Update pointers (wrap automatically with 2‑bit width)
            if (write_accepted) wr_ptr <= wr_ptr + ptr_t'(1);
            if (read_accepted)  rd_ptr <= rd_ptr + ptr_t'(1);

            // Update count and status flags
            count <= count_next;
            full  <= (count_next == cnt_t'(DEPTH));
            empty <= (count_next == cnt_t'(0));
        end
    end
endmodule
