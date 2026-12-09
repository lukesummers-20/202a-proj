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
    // storage
    logic [7:0] mem [0:3];

    // pointers and count
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] count; // 0..4

    // combinational decisions
    logic write_accept;
    logic read_accept;
    logic [2:0] next_count;
    logic [1:0] next_wr_ptr, next_rd_ptr;
    logic [7:0] next_rd_data;

    // ------------------------------------------------------------
    // combinational logic to compute next state
    // ------------------------------------------------------------
    always_comb begin
        // acceptance conditions based on current state
        write_accept = wr_en && (count < 3'd4);
        read_accept  = rd_en && (count > 3'd0);

        // default next values (hold current state)
        next_count   = count;
        next_wr_ptr  = wr_ptr;
        next_rd_ptr  = rd_ptr;
        next_rd_data = rd_data;

        // write path
        if (write_accept) begin
            next_wr_ptr = wr_ptr + 1'b1; // wrap automatically (2 bits)
        end

        // read path
        if (read_accept) begin
            next_rd_ptr  = rd_ptr + 1'b1;
            next_rd_data = mem[rd_ptr]; // capture oldest item
        end

        // update count (write adds, read subtracts)
        next_count = count + (write_accept ? 3'd1 : 3'd0)
                            - (read_accept  ? 3'd1 : 3'd0);
    end

    // ------------------------------------------------------------
    // sequential logic: state registers and memory write
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count    <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // state registers
            count   <= next_count;
            wr_ptr  <= next_wr_ptr;
            rd_ptr  <= next_rd_ptr;
            rd_data <= next_rd_data;

            // registered flags
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end
endmodule
