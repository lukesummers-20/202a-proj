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
    // ------------------------------------------------------------------------
    // Types
    // ------------------------------------------------------------------------
    typedef struct packed {
        logic [7:0] data;
    } fifo_entry_t;

    // ------------------------------------------------------------------------
    // Parameters
    // ------------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = 2; // log2(DEPTH)

    // ------------------------------------------------------------------------
    // Internal storage
    // ------------------------------------------------------------------------
    fifo_entry_t mem [0:DEPTH-1];

    logic [PTR_W-1:0] head;      // points to oldest element (to read)
    logic [PTR_W-1:0] tail;      // points to next write location
    logic [2:0]       count;     // number of stored items (0..4)

    // ------------------------------------------------------------------------
    // Control signals
    // ------------------------------------------------------------------------
    logic write_acc;
    logic read_acc;

    logic [PTR_W-1:0] head_next;
    logic [PTR_W-1:0] tail_next;
    logic [2:0]       count_next;

    // ------------------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------------------
    always_comb begin : next_state
        // default values (hold current state)
        write_acc = 1'b0;
        read_acc  = 1'b0;
        head_next = head;
        tail_next = tail;
        count_next = count;

        // write accepted only when not full
        if (wr_en && (count != 4)) begin
            write_acc = 1'b1;
            tail_next = tail + 1'b1;      // advance write pointer
            count_next = count_next + 1'b1;
        end

        // read accepted only when not empty
        if (rd_en && (count != 0)) begin
            read_acc = 1'b1;
            head_next = head + 1'b1;      // advance read pointer
            count_next = count_next - 1'b1;
        end
    end

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous reset
            count    <= 3'd0;
            head     <= {PTR_W{1'b0}};
            tail     <= {PTR_W{1'b0}};
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // write data to FIFO
            if (write_acc) begin
                mem[tail].data <= wr_data;
            end

            // read data from FIFO
            if (read_acc) begin
                rd_data <= mem[head].data;
            end

            // update pointers and count
            head  <= head_next;
            tail  <= tail_next;
            count <= count_next;

            // update status flags
            full  <= (count_next == 3'd4);
            empty <= (count_next == 3'd0);
        end
    end

endmodule
