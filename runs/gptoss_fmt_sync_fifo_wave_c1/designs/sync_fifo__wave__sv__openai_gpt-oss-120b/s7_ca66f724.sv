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
    // Parameters & Types
    // --------------------------------------------------------------------
    localparam int DEPTH = 4;
    localparam int PTR_W = $clog2(DEPTH);   // 2 bits
    localparam int CNT_W = $clog2(DEPTH+1); // 3 bits for 0..4

    typedef struct packed {
        logic [PTR_W-1:0] wptr;   // write pointer
        logic [PTR_W-1:0] rptr;   // read pointer
        logic [CNT_W-1:0] cnt;    // number of stored items (0‑4)
    } fifo_state_t;

    // --------------------------------------------------------------------
    // Storage
    // --------------------------------------------------------------------
    logic [7:0] mem [DEPTH-1:0];

    // --------------------------------------------------------------------
    // State registers
    // --------------------------------------------------------------------
    fifo_state_t state, next_state;

    // --------------------------------------------------------------------
    // Control signals
    // --------------------------------------------------------------------
    logic write_accepted;
    logic read_accepted;

    // --------------------------------------------------------------------
    // Combinational next‑state logic
    // --------------------------------------------------------------------
    always_comb begin : comb_logic
        // default: hold current state
        next_state = state;
        // acceptance conditions
        write_accepted = wr_en && (state.cnt != DEPTH);
        read_accepted  = rd_en && (state.cnt != 0);

        // write side
        if (write_accepted) begin
            next_state.wptr = state.wptr + 1'b1;
            next_state.cnt  = state.cnt + 1'b1;
        end

        // read side
        if (read_accepted) begin
            next_state.rptr = state.rptr + 1'b1;
            next_state.cnt  = next_state.cnt - 1'b1; // use already‑updated cnt if write also occurred
        end
    end

    // --------------------------------------------------------------------
    // Sequential logic
    // --------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state.wptr <= '0;
            state.rptr <= '0;
            state.cnt  <= '0;
            rd_data    <= 8'd0;
        end else begin
            state <= next_state;

            // write data into memory (when accepted)
            if (write_accepted) begin
                mem[state.wptr] <= wr_data;
            end

            // read data from memory (when accepted)
            if (read_accepted) begin
                rd_data <= mem[state.rptr];
            end
        end
    end

    // --------------------------------------------------------------------
    // Output flags
    // --------------------------------------------------------------------
    assign empty = (state.cnt == 0);
    assign full  = (state.cnt == DEPTH);

endmodule
