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
    logic [1:0] wr_ptr, rd_ptr;
    logic [2:0] cnt;  // can represent 0‑4

    // combinational control signals
    logic       write_accept, read_accept;
    logic [1:0] wr_ptr_next, rd_ptr_next;
    logic [2:0] cnt_next;

    // -----------------------------------------------------------------
    // Combinational logic for next state and control signals
    // -----------------------------------------------------------------
    always_comb begin
        // default (no operation)
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        cnt_next    = cnt;

        if (write_accept) begin
            wr_ptr_next = wr_ptr + 2'b01;
            cnt_next    = cnt + 3'd1;
        end
        if (read_accept) begin
            rd_ptr_next = rd_ptr + 2'b01;
            cnt_next    = cnt_next - 3'd1;
        end
    end

    // -----------------------------------------------------------------
    // Sequential logic: registers, memory write, read data output
    // -----------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'b00;
            rd_ptr   <= 2'b00;
            cnt      <= 3'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write into memory if permitted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // capture read data if permitted
            if (read_accept) rd_data <= mem[rd_ptr];

            // update pointers and count
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
