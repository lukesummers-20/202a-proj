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
    // ------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------
    localparam DEPTH = 4;
    localparam WIDTH = 8;
    localparam PTRW  = $clog2(DEPTH);   // pointer width (2)

    // ------------------------------------------------------------
    // Storage
    // ------------------------------------------------------------
    logic [WIDTH-1:0] mem [0:DEPTH-1];

    // ------------------------------------------------------------
    // Pointers and counter
    // ------------------------------------------------------------
    logic [PTRW-1:0] wptr, rptr;
    logic [2:0]      count;   // can hold values 0..4

    // ------------------------------------------------------------
    // Helper signals
    // ------------------------------------------------------------
    logic            write_accept;
    logic            read_accept;
    logic [PTRW-1:0]  wptr_next, rptr_next;
    logic [2:0]      count_next;
    logic [WIDTH-1:0] rd_data_next;
    logic            full_next, empty_next;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        write_accept = wr_en && !full;
        read_accept  = rd_en && !empty;

        // default (hold) values
        wptr_next   = wptr;
        rptr_next   = rptr;
        count_next  = count;
        rd_data_next = rd_data;

        // write side
        if (write_accept) begin
            wptr_next   = wptr + 1'b1;
            count_next  = count_next + 1'b1;
        end

        // read side
        if (read_accept) begin
            rd_data_next = mem[rptr];
            rptr_next    = rptr + 1'b1;
            count_next   = count_next - 1'b1;
        end

        // status flags derived from next count
        full_next  = (count_next == DEPTH);
        empty_next = (count_next == 0);
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            count    <= 3'd0;
            wptr     <= {PTRW{1'b0}};
            rptr     <= {PTRW{1'b0}};
            rd_data  <= {WIDTH{1'b0}};
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write to memory (if accepted)
            if (write_accept) begin
                mem[wptr] <= wr_data;
            end

            // update registers
            count   <= count_next;
            wptr    <= wptr_next;
            rptr    <= rptr_next;
            rd_data <= rd_data_next;
            full    <= full_next;
            empty   <= empty_next;
        end
    end
endmodule
