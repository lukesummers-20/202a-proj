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

    // pointers and counter
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;
    logic [2:0] cnt;          // range 0..4

    // combinational control signals
    logic write_accept;
    logic read_accept;
    logic [2:0] cnt_next;

    // -----------------------------------------------------------------
    // Determine whether a write or read transaction is accepted this cycle
    // -----------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && (cnt != 3'd4); // not full
        read_accept  = rd_en && (cnt != 3'd0); // not empty
        cnt_next     = cnt + (write_accept ? 3'd1 : 3'd0)
                           - (read_accept  ? 3'd1 : 3'd0);
    end

    // -----------------------------------------------------------------
    // Sequential logic
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // update count
            cnt <= cnt_next;

            // write operation
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
                wr_ptr      <= wr_ptr + 2'd1;
            end

            // read operation
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
                rd_ptr  <= rd_ptr + 2'd1;
            end

            // status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
