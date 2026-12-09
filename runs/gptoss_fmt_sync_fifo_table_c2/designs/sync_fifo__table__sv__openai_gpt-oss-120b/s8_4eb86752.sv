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
    // Internal storage
    // ------------------------------------------------------------
    logic [7:0] mem [0:3];          // 4‑deep FIFO storage
    logic [1:0] wr_ptr, rd_ptr;     // write/read pointers (mod 4)
    logic [2:0] cnt;                // number of items (0..4)

    // ------------------------------------------------------------
    // Combinational control signals and next‑state logic
    // ------------------------------------------------------------
    logic accept_write, accept_read;
    logic [1:0] nxt_wr_ptr, nxt_rd_ptr;
    logic [2:0] nxt_cnt;
    logic       nxt_full, nxt_empty;

    always_comb begin
        // acceptance conditions based on current count
        accept_write = wr_en && (cnt != 3'd4);
        accept_read  = rd_en && (cnt != 3'd0);

        // next pointers
        nxt_wr_ptr = (accept_write) ? wr_ptr + 2'd1 : wr_ptr;
        nxt_rd_ptr = (accept_read ) ? rd_ptr + 2'd1 : rd_ptr;

        // next count
        case ({accept_write, accept_read})
            2'b10: nxt_cnt = cnt + 3'd1;   // write only
            2'b01: nxt_cnt = cnt - 3'd1;   // read  only
            default: nxt_cnt = cnt;        // none or both (count unchanged)
        endcase

        // status flags for next cycle
        nxt_full  = (nxt_cnt == 3'd4);
        nxt_empty = (nxt_cnt == 3'd0);
    end

    // ------------------------------------------------------------
    // Sequential logic: state registers, memory write, read data
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            wr_ptr   <= 2'd0;
            rd_ptr   <= 2'd0;
            cnt      <= 3'd0;
            full     <= 1'b0;
            empty    <= 1'b1;
            rd_data  <= 8'd0;
        end else begin
            // update pointers and counters
            wr_ptr <= nxt_wr_ptr;
            rd_ptr <= nxt_rd_ptr;
            cnt    <= nxt_cnt;
            full   <= nxt_full;
            empty  <= nxt_empty;

            // write to memory (using current write pointer)
            if (accept_write) begin
                mem[wr_ptr] <= wr_data;
            end

            // capture read data (using current read pointer)
            if (accept_read) begin
                rd_data <= mem[rd_ptr];
            end
        end
    end
endmodule
