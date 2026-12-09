module sorting_engine #(
    parameter int N     = 8,   // Number of elements to sort (> 0)
    parameter int WIDTH = 8    // Bit-width of each element (> 0)
)(
    input  logic                  clk,       // Main clock, all ops on rising edge
    input  logic                  rst,       // Active-high asynchronous reset
    input  logic                  start,     // Start pulse: input data valid, begin sorting
    input  logic [N*WIDTH-1:0]    in_data,   // Unsorted array, element k at [k*WIDTH +: WIDTH]
    output logic                  done,      // One-cycle pulse: sorting complete, out_data valid
    output logic [N*WIDTH-1:0]    out_data   // Sorted array, index 0 = smallest
);

    // ------------------------------------------------------------------
    // Local parameters
    // ------------------------------------------------------------------
    // Total compare/swap operations: N passes * (N-1) comparisons each
    localparam int TOTAL = N * (N - 1);
    // Index of the final comparison (N==1 degenerates to a single no-op cycle)
    localparam int LAST  = (TOTAL > 0) ? (TOTAL - 1) : 0;

    // ------------------------------------------------------------------
    // FSM
    // ------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        SORTING = 2'd1,
        DONE    = 2'd2
    } state_t;

    state_t state;

    // ------------------------------------------------------------------
    // Internal storage and counters
    // ------------------------------------------------------------------
    logic [WIDTH-1:0] arr      [N-1:0];   // working array
    logic [WIDTH-1:0] next_arr [N-1:0];   // array after the current compare/swap
    int               j;                  // index of the current adjacent pair (j, j+1)
    int               cnt;                // total compare/swap operations performed

    // ------------------------------------------------------------------
    // Combinational compare-and-swap for the current pair
    // ------------------------------------------------------------------
    always_comb begin
        for (int k = 0; k < N; k++) begin
            next_arr[k] = arr[k];
        end
        if (N > 1) begin
            if (arr[j] > arr[j+1]) begin
                next_arr[j]   = arr[j+1];
                next_arr[j+1] = arr[j];
            end
        end
    end

    // ------------------------------------------------------------------
    // State / datapath register
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            j     <= 0;
            cnt   <= 0;
            for (int k = 0; k < N; k++) begin
                arr[k] <= '0;
            end
        end
        else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        for (int k = 0; k < N; k++) begin
                            arr[k] <= in_data[k*WIDTH +: WIDTH];
                        end
                        j     <= 0;
                        cnt   <= 0;
                        state <= SORTING;
                    end
                end

                SORTING: begin
                    for (int k = 0; k < N; k++) begin
                        arr[k] <= next_arr[k];
                    end
                    cnt <= cnt + 1;
                    // Advance pair index; wrap at end of each pass
                    if (j >= N - 2) begin
                        j <= 0;
                    end
                    else begin
                        j <= j + 1;
                    end
                    if (cnt == LAST) begin
                        state <= DONE;
                    end
                end

                DONE: begin
                    state <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Output register: updated only when a sort completes; not reset
    // ------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (state == SORTING && cnt == LAST) begin
            for (int k = 0; k < N; k++) begin
                out_data[k*WIDTH +: WIDTH] <= next_arr[k];
            end
        end
    end

    // ------------------------------------------------------------------
    // Done pulse: high for exactly one cycle in the DONE state
    // ------------------------------------------------------------------
    assign done = (state == DONE);

endmodule
