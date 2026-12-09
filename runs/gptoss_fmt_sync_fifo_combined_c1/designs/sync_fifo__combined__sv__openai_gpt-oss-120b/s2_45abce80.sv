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
    logic [2:0] cnt;          // 0 .. 4

    // combinational decision signals
    logic write_ok;
    logic read_ok;

    // next-state values (combinational)
    logic [2:0] cnt_next;
    logic [1:0] wr_ptr_next;
    logic [1:0] rd_ptr_next;

    // ------------------------------------------------------------
    // Combinational logic to compute next state and operation enables
    // ------------------------------------------------------------
    always_comb begin
        write_ok   = wr_en && !full;
        read_ok    = rd_en && !empty;

        cnt_next   = cnt;
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;

        if (write_ok) begin
            cnt_next   = cnt_next + 3'd1;
            wr_ptr_next = wr_ptr_next + 2'd1;
        end
        if (read_ok) begin
            cnt_next   = cnt_next - 3'd1;
            rd_ptr_next = rd_ptr_next + 2'd1;
        end
    end

    // ------------------------------------------------------------
    // Sequential logic: registers, memory write, read data, flags
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // update pointers and counter
            cnt    <= cnt_next;
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;

            // status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);

            // write into memory if permitted
            if (write_ok) begin
                mem[wr_ptr] <= wr_data;
            end

            // read from memory if permitted
            if (read_ok) begin
                rd_data <= mem[rd_ptr];
            end
        end
    end

endmodule
