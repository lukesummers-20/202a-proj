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
    // Types
    // --------------------------------------------------------------------
    typedef enum logic [1:0] {
        OP_IDLE  = 2'b00,
        OP_WRITE = 2'b01,
        OP_READ  = 2'b10,
        OP_RW    = 2'b11
    } op_t;

    // --------------------------------------------------------------------
    // Parameters
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH); // 2

    // --------------------------------------------------------------------
    // Registers
    // --------------------------------------------------------------------
    logic [7:0]               mem [DEPTH-1:0];
    logic [PTR_W-1:0]         wptr;      // write pointer
    logic [PTR_W-1:0]         rptr;      // read pointer
    logic [2:0]               cnt;       // number of stored items (0‑4)

    // --------------------------------------------------------------------
    // Combinational logic – operation decision
    // --------------------------------------------------------------------
    op_t op;
    always_comb begin
        op = OP_IDLE;
        if (wr_en && !full) begin
            if (rd_en && !empty)
                op = OP_RW;
            else
                op = OP_WRITE;
        end else if (rd_en && !empty) begin
            op = OP_READ;
        end
    end

    // --------------------------------------------------------------------
    // Next-state calculations
    // --------------------------------------------------------------------
    logic [PTR_W-1:0] wptr_next;
    logic [PTR_W-1:0] rptr_next;
    logic [2:0]       cnt_next;

    always_comb begin
        // default (hold)
        wptr_next = wptr;
        rptr_next = rptr;
        cnt_next  = cnt;

        case (op)
            OP_WRITE: begin
                wptr_next = wptr + 1'b1;
                cnt_next  = cnt + 1'b1;
            end
            OP_READ: begin
                rptr_next = rptr + 1'b1;
                cnt_next  = cnt - 1'b1;
            end
            OP_RW: begin
                wptr_next = wptr + 1'b1;
                rptr_next = rptr + 1'b1;
                // cnt unchanged
            end
            default: ; // hold
        endcase
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cnt      <= 3'd0;
            wptr     <= {PTR_W{1'b0}};
            rptr     <= {PTR_W{1'b0}};
            rd_data  <= 8'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
        end else begin
            // Write memory when a write is accepted
            if (op == OP_WRITE || op == OP_RW) begin
                mem[wptr] <= wr_data;
            end

            // Capture read data when a read is accepted
            if (op == OP_READ || op == OP_RW) begin
                rd_data <= mem[rptr];
            end

            // Update pointers and count
            wptr <= wptr_next;
            rptr <= rptr_next;
            cnt  <= cnt_next;

            // Update status flags (registered)
            full  <= (cnt_next == 3'd4);
            empty <= (cnt_next == 3'd0);
        end
    end

endmodule
