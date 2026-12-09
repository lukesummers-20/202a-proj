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
    logic [2:0] cnt;   // 0..4

    // handshakes
    logic write_accept, read_accept;

    // next-state combinational logic
    logic [1:0] wptr_n, rptr_n;
    logic [2:0] cnt_n;
    logic [7:0] rd_data_n;

    always_comb begin
        // acceptance conditions
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // default (hold current state)
        wptr_n    = wptr;
        rptr_n    = rptr;
        cnt_n     = cnt;
        rd_data_n = rd_data;

        // write side
        if (write_accept) begin
            wptr_n = wptr + 2'd1;   // advance write pointer
        end

        // read side
        if (read_accept) begin
            rd_data_n = mem[rptr]; // capture oldest item
            rptr_n    = rptr + 2'd1; // advance read pointer
        end

        // count update
        cnt_n = cnt + write_accept - read_accept;
    end

    // sequential logic
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wptr     <= 2'd0;
            rptr     <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory using the current write pointer
            if (write_accept) begin
                mem[wptr] <= wr_data;
            end

            // update state
            cnt     <= cnt_n;
            wptr    <= wptr_n;
            rptr    <= rptr_n;
            rd_data <= rd_data_n;
            full    <= (cnt_n == 3'd4);
            empty   <= (cnt_n == 3'd0);
        end
    end
endmodule
