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

    // pointers and count
    logic [1:0] wptr, rptr;
    logic [2:0] cnt;               // 0..4

    // combinational signals
    logic write_accepted, read_accepted;
    logic [1:0] wptr_next, rptr_next;
    logic [2:0] cnt_next;

    // -------------------------------------------------
    // combinational logic for next state
    // -------------------------------------------------
    always_comb begin
        write_accepted = wr_en && !full;
        read_accepted  = rd_en && !empty;

        // default: hold current values
        wptr_next = wptr;
        rptr_next = rptr;
        cnt_next  = cnt;

        if (write_accepted) begin
            wptr_next = wptr + 2'd1;
            cnt_next  = cnt_next + 3'd1;
        end
        if (read_accepted) begin
            rptr_next = rptr + 2'd1;
            cnt_next  = cnt_next - 3'd1;
        end
    end

    // -------------------------------------------------
    // sequential logic (state update, registers)
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wptr     <= 2'd0;
            rptr     <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory
            if (write_accepted)
                mem[wptr] <= wr_data;

            // capture read data
            if (read_accepted)
                rd_data <= mem[rptr];

            // update pointers and count
            wptr <= wptr_next;
            rptr <= rptr_next;
            cnt  <= cnt_next;

            // update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
