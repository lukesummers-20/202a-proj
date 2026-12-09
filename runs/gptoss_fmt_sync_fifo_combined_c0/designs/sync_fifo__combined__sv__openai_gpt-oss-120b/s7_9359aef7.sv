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

    // pointers and count
    logic [1:0] write_ptr, read_ptr;
    logic [2:0] count; // can hold 0..4

    // control signals
    logic write_accept, read_accept;

    // next-state combinational logic
    logic [1:0] wp_next, rp_next;
    logic [2:0] cnt_next;
    logic        full_next, empty_next;
    logic [7:0]  rd_data_next;

    // ------------------------------------------------------------
    // combinational next-state computation
    // ------------------------------------------------------------
    always_comb begin
        // acceptance conditions based on current status
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // default (no change)
        wp_next       = write_ptr;
        rp_next       = read_ptr;
        cnt_next      = count;
        rd_data_next  = rd_data;

        // write path
        if (write_accept) begin
            wp_next  = write_ptr + 2'd1;
            cnt_next = cnt_next + 3'd1;
        end

        // read path
        if (read_accept) begin
            rd_data_next = fifo_mem[read_ptr];
            rp_next      = read_ptr + 2'd1;
            cnt_next     = cnt_next - 3'd1;
        end

        // flag updates
        full_next  = (cnt_next == 3'd4);
        empty_next = (cnt_next == 3'd0);
    end

    // ------------------------------------------------------------
    // sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            write_ptr <= 2'd0;
            read_ptr  <= 2'd0;
            count     <= 3'd0;
            rd_data   <= 8'd0;
            full      <= 1'b0;
            empty     <= 1'b1;
        end else begin
            // memory write (must use old write_ptr)
            if (write_accept) begin
                fifo_mem[write_ptr] <= wr_data;
            end

            // register state updates
            write_ptr <= wp_next;
            read_ptr  <= rp_next;
            count     <= cnt_next;
            rd_data   <= rd_data_next;
            full      <= full_next;
            empty     <= empty_next;
        end
    end
endmodule
