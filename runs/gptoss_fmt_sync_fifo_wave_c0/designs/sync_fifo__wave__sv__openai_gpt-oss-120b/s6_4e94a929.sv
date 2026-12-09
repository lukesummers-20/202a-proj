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
    logic [1:0] wr_ptr, rd_ptr;   // 2 bits for 4 locations
    logic [2:0] cnt;              // 0..4 items (needs 3 bits)

    // Handshake signals
    logic write_accept, read_accept;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] cnt_next;

    // ------------------------------------------------------------
    // Combinational logic for control and status
    // ------------------------------------------------------------
    always_comb begin
        // Acceptance conditions
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // Next pointer values
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        if (write_accept) wr_ptr_next = wr_ptr + 1'b1;
        if (read_accept)  rd_ptr_next = rd_ptr + 1'b1;

        // Next count (add for write, subtract for read)
        cnt_next = cnt;
        if (write_accept) cnt_next = cnt_next + 1'b1;
        if (read_accept)  cnt_next = cnt_next - 1'b1;

        // Status flags
        full  = (cnt == 3'd4);
        empty = (cnt == 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic: registers, memory write, read data capture
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr <= 2'd0;
            rd_ptr <= 2'd0;
            cnt    <= 3'd0;
            rd_data <= 8'd0;
        end else begin
            // Update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Write data into FIFO
            if (write_accept) begin
                mem[wr_ptr] <= wr_data;
            end

            // Capture read data
            if (read_accept) begin
                rd_data <= mem[rd_ptr];
            end
        end
    end
endmodule
