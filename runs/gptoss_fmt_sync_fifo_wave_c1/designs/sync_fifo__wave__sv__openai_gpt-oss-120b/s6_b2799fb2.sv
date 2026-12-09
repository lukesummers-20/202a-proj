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

    // --------------------------------------------------------------------
    //  Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2;               // log2(DEPTH)

    // --------------------------------------------------------------------
    //  Internal storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    //  Pointers and counter
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wptr, rptr;
    logic [2:0]       count;               // can represent 0‑4

    // --------------------------------------------------------------------
    //  Control signals
    // --------------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;
    logic [2:0] count_next;
    logic [PTR_W-1:0] wptr_next, rptr_next;

    // --------------------------------------------------------------------
    //  Combinational logic for next state
    // --------------------------------------------------------------------
    always_comb begin
        // write is accepted only when not full
        write_accepted = wr_en && !full;

        // read is accepted only when not empty
        read_accepted  = rd_en && !empty;

        // next count (saturates because write/read are masked by full/empty)
        count_next = count
                   + (write_accepted ? 3'd1 : 3'd0)
                   - (read_accepted  ? 3'd1 : 3'd0);

        // next write pointer (wrap modulo DEPTH)
        if (write_accepted) begin
            wptr_next = (wptr == PTR_W'(DEPTH-1)) ? PTR_W'(0) : wptr + PTR_W'(1);
        end else begin
            wptr_next = wptr;
        end

        // next read pointer (wrap modulo DEPTH)
        if (read_accepted) begin
            rptr_next = (rptr == PTR_W'(DEPTH-1)) ? PTR_W'(0) : rptr + PTR_W'(1);
        end else begin
            rptr_next = rptr;
        end
    end

    // --------------------------------------------------------------------
    //  Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // reset state
            wptr     <= PTR_W'(0);
            rptr     <= PTR_W'(0);
            count    <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // write data into memory if accepted
            if (write_accepted) begin
                mem[wptr] <= wr_data;
            end

            // update pointers and counter
            wptr  <= wptr_next;
            rptr  <= rptr_next;
            count <= count_next;

            // update status flags
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);

            // register read data when a read is accepted
            if (read_accepted) begin
                rd_data <= mem[rptr];
            end
        end
    end

endmodule
