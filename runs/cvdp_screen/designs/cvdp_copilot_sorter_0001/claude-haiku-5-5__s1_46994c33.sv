module sorting_engine #(
    parameter int N     = 8,  // Number of elements to sort (> 0)
    parameter int WIDTH = 8   // Bit-width of each element (> 0)
) (
    input  logic                  clk,       // Main clock, all operations on rising edge
    input  logic                  rst,       // Active-high asynchronous reset
    input  logic                  start,     // Pulse: input data valid, begin sorting
    input  logic [N*WIDTH-1:0]    in_data,   // Unsorted array (element 0 in LSBs)
    output logic                  done,      // Pulse: sorting complete, out_data valid
    output logic [N*WIDTH-1:0]    out_data   // Sorted array (ascending, index 0 smallest)
);

    // -------------------------------------------------------------------------
    // Local types and state encoding
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        SORTING = 2'd1,
        DONE    = 2'd2
    } state_t;

    state_t state;

    // Working array
    logic [WIDTH-1:0] arr [N];

    // Pass counter (0 .. N-1) and comparison index within a pass (0 .. N-2)
    int pass;
    int idx;

    // -------------------------------------------------------------------------
    // Sequential FSM and datapath
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            pass  <= 0;
            idx   <= 0;
        end
        else begin
            // Default: done is a single-cycle pulse
            done <= 1'b0;

            case (state)
                // -------------------------------------------------------------
                // IDLE: wait for start, latch input array
                // -------------------------------------------------------------
                IDLE: begin
                    if (start) begin
                        for (int k = 0; k < N; k++) begin
                            arr[k] <= in_data[k*WIDTH +: WIDTH];
                        end
                        pass  <= 0;
                        idx   <= 0;
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE;   // Single element is already sorted
                    end
                end

                // -------------------------------------------------------------
                // SORTING: one compare/swap per clock cycle
                // N passes, each with N-1 adjacent comparisons => N*(N-1) cycles
                // -------------------------------------------------------------
                SORTING: begin
                    // Compare adjacent elements and swap if out of order
                    if (arr[idx] > arr[idx+1]) begin
                        arr[idx]   <= arr[idx+1];
                        arr[idx+1] <= arr[idx];
                    end

                    if (idx == N-2) begin
                        idx  <= 0;
                        pass <= pass + 1;
                        if (pass == N-1) begin
                            // Last compare of last pass completed
                            state <= DONE;
                        end
                    end
                    else begin
                        idx <= idx + 1;
                    end
                end

                // -------------------------------------------------------------
                // DONE: publish sorted array and pulse done for one cycle
                // (out_data is updated only here, so it holds previous results
                //  until a new sort completes)
                // -------------------------------------------------------------
                DONE: begin
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Output register: loaded only when a sort completes (no reset, by spec)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (state == DONE) begin
            for (int k = 0; k < N; k++) begin
                out_data[k*WIDTH +: WIDTH] <= arr[k];
            end
        end
    end

endmodule
