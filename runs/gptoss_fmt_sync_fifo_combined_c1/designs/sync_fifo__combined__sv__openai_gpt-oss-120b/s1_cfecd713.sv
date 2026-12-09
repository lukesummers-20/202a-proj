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
    // FIFO storage (depth 4, width 8)
    // ------------------------------------------------------------
    logic [7:0] mem [0:3];

    // ------------------------------------------------------------
    // FIFO state record
    // ------------------------------------------------------------
    typedef struct packed {
        logic [1:0] rd_ptr;   // read pointer
        logic [1:0] wr_ptr;   // write pointer
        logic [2:0] cnt;     // number of stored items (0..4)
    } fifo_state_t;

    fifo_state_t state_reg, state_next;

    // ------------------------------------------------------------
    // Internal control signals
    // ------------------------------------------------------------
    logic write_ok;
    logic read_ok;
    logic [7:0] rd_data_next;

    // ------------------------------------------------------------
    // combinational next‑state logic
    // ------------------------------------------------------------
    always_comb begin
        // default: hold current state
        state_next = state_reg;

        // write and read acceptance
        write_ok = wr_en && (state_reg.cnt != 3'd4);
        read_ok  = rd_en && (state_reg.cnt != 3'd0);

        // next read pointer
        if (read_ok)
            state_next.rd_ptr = state_reg.rd_ptr + 2'd1;

        // next write pointer
        if (write_ok)
            state_next.wr_ptr = state_reg.wr_ptr + 2'd1;

        // next count
        case ({write_ok, read_ok})
            2'b00: state_next.cnt = state_reg.cnt;
            2'b01: state_next.cnt = state_reg.cnt - 3'd1;
            2'b10: state_next.cnt = state_reg.cnt + 3'd1;
            2'b11: state_next.cnt = state_reg.cnt; // count unchanged
        endcase

        // next output data
        if (read_ok)
            rd_data_next = mem[state_reg.rd_ptr];
        else
            rd_data_next = rd_data;
    end

    // ------------------------------------------------------------
    // sequential logic (registers, memory write)
    // ------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            // synchronous active‑low reset
            state_reg <= '{rd_ptr:2'd0, wr_ptr:2'd0, cnt:3'd0};
            rd_data   <= 8'd0;
        end else begin
            // state update
            state_reg <= state_next;
            // output data register
            rd_data   <= rd_data_next;
            // memory write (uses current write pointer)
            if (write_ok)
                mem[state_reg.wr_ptr] <= wr_data;
        end
    end

    // ------------------------------------------------------------
    // registered status flags
    // ------------------------------------------------------------
    assign full  = (state_reg.cnt == 3'd4);
    assign empty = (state_reg.cnt == 3'd0);

endmodule
