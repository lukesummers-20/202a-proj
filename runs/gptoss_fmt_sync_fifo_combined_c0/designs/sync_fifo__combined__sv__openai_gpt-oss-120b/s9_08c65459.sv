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
    // FIFO storage
    logic [7:0] mem [0:3];

    // Pointers and count
    logic [1:0] rd_ptr;
    logic [1:0] wr_ptr;
    logic [2:0] count;       // 0..4

    // Control signals
    logic write_accept;
    logic read_accept;
    logic [2:0] next_count;

    // combinational logic for accept signals and next count
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;
        case ({write_accept, read_accept})
            2'b00:   next_count = count;
            2'b01:   next_count = count - 1;
            2'b10:   next_count = count + 1;
            2'b11:   next_count = count; // count unchanged when both succeed
        endcase
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            rd_ptr    <= 2'd0;
            wr_ptr    <= 2'd0;
            count     <= 3'd0;
            rd_data   <= 8'd0;
            full      <= 1'b0;
            empty     <= 1'b1;
        end else begin
            // write operation
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr       <= wr_ptr + 2'd1;
            end

            // read operation
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // update count and status flags
            count <= next_count;
            full  <= (next_count == 3'd4);
            empty <= (next_count == 3'd0);
        end
    end
endmodule
