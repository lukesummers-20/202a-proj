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
    logic [7:0] fifo_mem [0:3];

    // pointers
    logic [1:0] wr_ptr;
    logic [1:0] rd_ptr;

    // item count (0..4)
    logic [2:0] cnt;

    // combinational status
    always_comb begin
        empty = (cnt == 3'd0);
        full  = (cnt == 3'd4);
    end

    // main sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr  <= 2'd0;
            rd_ptr  <= 2'd0;
            cnt     <= 3'd0;
            rd_data <= 8'd0;
        end else begin
            // determine which operations are allowed this cycle
            logic write_ok;
            logic read_ok;
            write_ok = wr_en && !full;
            read_ok  = rd_en && !empty;

            // perform read (if allowed)
            if (read_ok) begin
                rd_data <= fifo_mem[rd_ptr];
            end

            // perform write (if allowed)
            if (write_ok) begin
                fifo_mem[wr_ptr] <= wr_data;
            end

            // update pointers
            if (write_ok && !read_ok) begin
                wr_ptr <= wr_ptr + 1'b1;
            end else if (read_ok && !write_ok) begin
                rd_ptr <= rd_ptr + 1'b1;
            end else if (write_ok && read_ok) begin
                wr_ptr <= wr_ptr + 1'b1;
                rd_ptr <= rd_ptr + 1'b1;
            end

            // update count
            case ({write_ok, read_ok})
                2'b10: cnt <= cnt + 1'b1;   // write only
                2'b01: cnt <= cnt - 1'b1;   // read only
                default: cnt <= cnt;        // both or none
            endcase
        end
    end

endmodule
