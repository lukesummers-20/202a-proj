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

    // Memory storage
    logic [7:0] mem [0:3];

    // Pointer and counter
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt;   // can hold values 0‑4

    // Control signals
    logic write_allowed, read_allowed;

    // Next‑state/combinational logic
    logic [2:0] cnt_next;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [7:0] rd_data_next;

    always_comb begin
        // Default: hold current state
        write_allowed = wr_en && (cnt != 3'd4);
        read_allowed  = rd_en && (cnt != 3'd0);

        cnt_next     = cnt;
        wr_ptr_next  = wr_ptr;
        rd_ptr_next  = rd_ptr;
        rd_data_next = rd_data;   // hold previous data if no read

        // Write path
        if (write_allowed) begin
            cnt_next    = cnt_next + 3'd1;
            wr_ptr_next = wr_ptr_next + 2'd1;
        end

        // Read path
        if (read_allowed) begin
            cnt_next    = cnt_next - 3'd1;
            rd_ptr_next = rd_ptr_next + 2'd1;
            rd_data_next = mem[rd_ptr]; // oldest item
        end
    end

    // Sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            cnt     <= cnt_next;
            wr_ptr  <= wr_ptr_next;
            rd_ptr  <= rd_ptr_next;
            rd_data <= rd_data_next;

            // Memory write (non‑blocking, uses original write pointer)
            if (write_allowed) begin
                mem[wr_ptr] <= wr_data;
            end

            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
