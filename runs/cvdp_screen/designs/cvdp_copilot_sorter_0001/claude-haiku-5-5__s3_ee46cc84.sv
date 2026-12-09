module sorting_engine #(
    parameter int N     = 8,   // Number of elements to sort (> 0)
    parameter int WIDTH = 8    // Bit-width of each element (> 0)
) (
    input  logic                    clk,       // Main clock, all ops on rising edge
    input  logic                    rst,       // Active-high asynchronous reset
    input  logic                    start,     // Pulse: input valid, begin sorting
    input  logic [N*WIDTH-1:0]      in_data,   // Unsorted array, element i = in_data[i*WIDTH +: WIDTH]
    output logic                    done,      // One-cycle pulse when out_data is valid
    output logic [N*WIDTH-1:0]      out_data   // Sorted array, ascending (index 0 = smallest)
);

    // Index width: enough bits to address indices 0..N-1
    localparam int IW = (N < 2) ? 1 : $clog2(N);

    typedef enum logic [1:0] {IDLE, SORTING, DONE_S} state_t;

    state_t               state;
    logic [WIDTH-1:0]     arr [N];
    logic [IW-1:0]        pass_cnt;   // 0 .. N-1
    logic [IW-1:0]        idx;        // 0 .. N-2 (comparison index)

    // FSM and bubble-sort datapath
    // Schedule: N passes x (N-1) compare/swap steps = N*(N-1) clock cycles.
    // Latency from start sampling to done assertion = N*(N-1)+2 clock edges
    // (load edge + N*(N-1) compare edges + one DONE/output edge).
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state    <= IDLE;
            done     <= 1'b0;
            pass_cnt <= '0;
            idx      <= '0;
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        for (int i = 0; i < N; i++) begin
                            arr[i] <= in_data[i*WIDTH +: WIDTH];
                        end
                        pass_cnt <= '0;
                        idx      <= '0;
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE_S;   // Single element is already sorted
                    end
                end

                SORTING: begin
                    // Compare-and-swap adjacent elements (ascending order)
                    if (arr[idx] > arr[idx+1]) begin
                        arr[idx]   <= arr[idx+1];
                        arr[idx+1] <= arr[idx];
                    end

                    // Advance comparison index / pass counter
                    if (idx == IW'(N-2)) begin
                        idx      <= '0;
                        pass_cnt <= pass_cnt + 1'b1;
                    end else begin
                        idx <= idx + 1'b1;
                    end

                    // Last comparison of last pass completed
                    if ((pass_cnt == IW'(N-1)) && (idx == IW'(N-2)))
                        state <= DONE_S;
                end

                DONE_S: begin
                    // Output register loaded in the separate block below;
                    // assert done for exactly one cycle.
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

    // Output register: updated only when sorting completes; not reset,
    // holds its value until the next sort completes.
    always_ff @(posedge clk) begin
        if (state == DONE_S) begin
            for (int i = 0; i < N; i++) begin
                out_data[i*WIDTH +: WIDTH] <= arr[i];
            end
        end
    end

endmodule
