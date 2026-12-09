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

    // ---------- FIFO storage ----------
    logic [7:0] mem [0:3];                     // 4‑deep, 8‑bit words

    // ---------- Packed state ----------
    typedef struct packed {
        logic [1:0] wptr;                     // write pointer (0‑3)
        logic [1:0] rptr;                     // read  pointer (0‑3)
        logic [2:0] cnt;                      // number of stored items (0‑4)
    } fifo_state_t;

    fifo_state_t state, next_state;

    // ---------- Control signals ----------
    logic write_accept, full_cur, empty_cur;
    logic read_accept;

    // ---------- Combinational next‑state logic ----------
    always_comb begin
        // default: hold current state
        next_state = state;

        // current status flags derived from state
        full_cur   = (state.cnt == 3'd4);
        empty_cur  = (state.cnt == 3'd0);

        // acceptance conditions
        write_accept = wr_en && !full_cur;
        read_accept  = rd_en && !empty_cur;

        // pointer updates
        if (write_accept) begin
            next_state.wptr = state.wptr + 2'd1;   // wrap automatically (2‑bit)
        end
        if (read_accept) begin
            next_state.rptr = state.rptr + 2'd1;
        end

        // count update
        next_state.cnt = state.cnt
                       + (write_accept ? 3'd1 : 3'd0)
                       - (read_accept  ? 3'd1 : 3'd0);
    end

    // ---------- Sequential logic ----------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state       <= '{wptr:2'd0, rptr:2'd0, cnt:3'd0};
            rd_data     <= 8'd0;
            full        <= 1'b0;
            empty       <= 1'b1;
        end else begin
            // write data into FIFO if accepted
            if (write_accept) begin
                mem[state.wptr] <= wr_data;
            end

            // read data from FIFO if accepted
            if (read_accept) begin
                rd_data <= mem[state.rptr];
            end

            // update state
            state <= next_state;

            // update status flags (registered)
            full  <= (next_state.cnt == 3'd4);
            empty <= (next_state.cnt == 3'd0);
        end
    end

endmodule
