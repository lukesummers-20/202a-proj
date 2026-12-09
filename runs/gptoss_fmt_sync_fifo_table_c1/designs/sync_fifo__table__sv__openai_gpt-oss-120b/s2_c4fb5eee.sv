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
    logic [1:0] head, tail;          // read and write pointers
    logic [2:0] n;                    // number of items stored (0..4)

    // Acceptance signals
    logic write_accept;
    logic read_accept;

    // -------------------------------------------------
    // Combinational logic: determine if operations are accepted
    // -------------------------------------------------
    always_comb begin
        write_accept = wr_en && (n != 3'd4);
        read_accept  = rd_en && (n != 3'd0);
    end

    // -------------------------------------------------
    // Next state calculations
    // -------------------------------------------------
    logic [2:0] n_next;
    logic [1:0] head_next;
    logic [1:0] tail_next;

    assign n_next    = n + (write_accept ? 3'd1 : 3'd0) - (read_accept ? 3'd1 : 3'd0);
    assign head_next = head + (read_accept ? 2'd1 : 2'd0);
    assign tail_next = tail + (write_accept ? 2'd1 : 2'd0);

    // -------------------------------------------------
    // Sequential logic
    // -------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // Synchronous reset (active low)
            n       <= 3'd0;
            head    <= 2'd0;
            tail    <= 2'd0;
            full    <= 1'b0;
            empty   <= 1'b1;
            rd_data <= 8'd0;
        end else begin
            // Update count and pointers
            n    <= n_next;
            head <= head_next;
            tail <= tail_next;

            // Register status flags (based on next count)
            full  <= (n_next == 3'd4);
            empty <= (n_next == 3'd0);

            // Capture read data when a read is accepted
            if (read_accept) begin
                rd_data <= mem[head];
            end
        end
    end

    // Write to FIFO memory when a write is accepted
    always_ff @(posedge clk) begin
        if (write_accept) begin
            mem[tail] <= wr_data;
        end
    end

endmodule
