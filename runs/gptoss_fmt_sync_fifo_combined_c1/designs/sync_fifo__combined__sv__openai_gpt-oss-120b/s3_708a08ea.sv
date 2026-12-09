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
    logic [7:0] mem [3:0];

    // pointers and count
    logic [1:0] rd_ptr, wr_ptr;
    logic [2:0] count; // 0..4

    // combinational control signals
    logic write_accepted, read_accepted;
    logic [2:0] count_next;
    logic [1:0] rd_ptr_next, wr_ptr_next;
    logic [7:0] rd_data_next;

    // --------------------------------------------------------------------
    // Determine acceptance of operations based on current state
    // --------------------------------------------------------------------
    always_comb begin
        write_accepted = wr_en && (count != 3'd4);
        read_accepted  = rd_en && (count != 3'd0);

        // default (hold) values
        count_next   = count;
        rd_ptr_next  = rd_ptr;
        wr_ptr_next  = wr_ptr;
        rd_data_next = rd_data;

        // write side
        if (write_accepted) begin
            wr_ptr_next = wr_ptr + 2'd1;
        end

        // read side
        if (read_accepted) begin
            rd_data_next = mem[rd_ptr];
            rd_ptr_next  = rd_ptr + 2'd1;
        end

        // update count based on accepted operations
        case ({write_accepted, read_accepted})
            2'b10: count_next = count + 3'd1; // write only
            2'b01: count_next = count - 3'd1; // read only
            default: count_next = count; // both or none -> no change
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic: registers, memory write, flag updates
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count    <= 3'd0;
            rd_ptr   <= 2'd0;
            wr_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // store incoming data if write is accepted
            if (write_accepted) begin
                mem[wr_ptr] <= wr_data;
            end

            // advance state
            count   <= count_next;
            rd_ptr  <= rd_ptr_next;
            wr_ptr  <= wr_ptr_next;
            rd_data <= rd_data_next;

            // update status flags (registered, reflect post‑edge state)
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end
endmodule
