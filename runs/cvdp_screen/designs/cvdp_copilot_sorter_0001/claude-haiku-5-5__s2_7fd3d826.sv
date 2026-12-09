module sorting_engine #(
    parameter int N     = 8,   // Number of elements to sort (> 0)
    parameter int WIDTH = 8    // Bit-width of each element (> 0)
)(
    input  logic                 clk,       // Main clock, all ops on rising edge
    input  logic                 rst,       // Active-high asynchronous reset
    input  logic                 start,     // Pulse: input valid, begin sorting
    input  logic [N*WIDTH-1:0]   in_data,   // Unsorted array (element 0 in LSBs)
    output logic                 done,      // 1-cycle pulse: out_data valid
    output logic [N*WIDTH-1:0]   out_data   // Sorted array (ascending, idx 0 = min)
);

    // ------------------------------------------------------------------
    // Local parameters and types
    // ------------------------------------------------------------------
    localparam int TOTAL = N * (N - 1);   // Total compare/swap steps

    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        SORTING = 2'd1,
        DONE    = 2'd2
    } state_t;

    state_t state;

    logic [WIDTH-1:0] work [N];           // Internal working array
    integer           idx;                // Comparator index within a pass (0..N-2)
    integer           cnt;                // Global step counter (0..TOTAL-1)

    // ------------------------------------------------------------------
    // FSM and datapath
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            idx   <= 0;
            cnt   <= 0;
        end else begin
            done <= 1'b0;   // default: done is a single-cycle pulse

            case (state)
                // ----------------------------------------------------------
                IDLE: begin
                    if (start) begin
                        // Load unsorted data into working storage
                        for (int k = 0; k < N; k++) begin
                            work[k] <= in_data[k*WIDTH +: WIDTH];
                        end
                        idx   <= 0;
                        cnt   <= 0;
                        state <= (TOTAL == 0) ? DONE : SORTING;
                    end
                end

                // ----------------------------------------------------------
                // One compare/swap per clock cycle.
                // N passes, each with N-1 adjacent comparisons => N*(N-1) steps.
                SORTING: begin
                    if (work[idx] > work[idx+1]) begin
                        work[idx]   <= work[idx+1];
                        work[idx+1] <= work[idx];
                    end

                    if (idx == N - 2) begin
                        idx <= 0;
                    end else begin
                        idx <= idx + 1;
                    end

                    if (cnt == TOTAL - 1) begin
                        state <= DONE;
                    end
                    cnt <= cnt + 1;
                end

                // ----------------------------------------------------------
                // Publish the sorted array and pulse done.
                DONE: begin
                    for (int k = 0; k < N; k++) begin
                        out_data[k*WIDTH +: WIDTH] <= work[k];
                    end
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
