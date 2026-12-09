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
    // Internal storage
    // --------------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑deep FIFO memory
    logic [1:0] wr_ptr;            // write pointer (0‑3)
    logic [1:0] rd_ptr;            // read  pointer (0‑3)
    logic [2:0] cnt;               // number of items stored (0‑4)

    // --------------------------------------------------------------------
    // Combinational control signals
    // --------------------------------------------------------------------
    logic write_accept;
    logic read_accept;
    logic [1:0] wr_ptr_next;
    logic [1:0] rd_ptr_next;
    logic [2:0] cnt_next;

    always_comb begin
        // Accept conditions (ignore when full/empty)
        write_accept = wr_en && (cnt != 3'd4);
        read_accept  = rd_en && (cnt != 3'd0);

        // Default next values keep current state
        wr_ptr_next = wr_ptr;
        rd_ptr_next = rd_ptr;
        cnt_next    = cnt;

        // Pointer updates
        if (write_accept) wr_ptr_next = wr_ptr + 2'b01;
        if (read_accept ) rd_ptr_next = rd_ptr + 2'b01;

        // Counter updates
        case ({write_accept, read_accept})
            2'b10: cnt_next = cnt + 3'd1; // write only
            2'b01: cnt_next = cnt - 3'd1; // read only
            default: cnt_next = cnt;      // both or none
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write data into FIFO if accepted
            if (write_accept) mem[wr_ptr] <= wr_data;

            // Capture read data if read accepted
            if (read_accept) rd_data <= mem[rd_ptr];

            // Update state
            wr_ptr <= wr_ptr_next;
            rd_ptr <= rd_ptr_next;
            cnt    <= cnt_next;

            // Update status flags
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end
endmodule
