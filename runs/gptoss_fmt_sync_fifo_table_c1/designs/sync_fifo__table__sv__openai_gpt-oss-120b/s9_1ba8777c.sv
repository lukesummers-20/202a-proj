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
    logic [7:0] fifo_mem [0:3];

    // Pointers and counter
    logic [1:0] head;
    logic [1:0] tail;
    logic [2:0] count;   // can represent 0..4

    // Internal combinational signals
    logic       write_acc;
    logic       read_acc;
    logic [1:0] head_next;
    logic [1:0] tail_next;
    logic [2:0] count_next;
    logic [7:0] rd_data_next;

    // ------------------------------------------------------------
    // Combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // defaults
        write_acc   = wr_en && !full;
        read_acc    = rd_en && !empty;

        head_next   = head;
        tail_next   = tail;
        count_next  = count;
        rd_data_next = rd_data;

        // write path
        if (write_acc) begin
            tail_next  = tail + 1'b1;
            count_next = count_next + 1'b1;
        end

        // read path
        if (read_acc) begin
            rd_data_next = fifo_mem[head];
            head_next    = head + 1'b1;
            count_next   = count_next - 1'b1;
        end
    end

    // ------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            head      <= 2'd0;
            tail      <= 2'd0;
            count     <= 3'd0;
            rd_data   <= 8'd0;
            full      <= 1'b0;
            empty     <= 1'b1;
        end else begin
            // Register the next state
            head   <= head_next;
            tail   <= tail_next;
            count  <= count_next;
            rd_data<= rd_data_next;
            full   <= (count_next == 3'd4);
            empty  <= (count_next == 3'd0);

            // Memory write (non‑blocking)
            if (write_acc) begin
                fifo_mem[tail] <= wr_data;
            end
        end
    end

endmodule
