module sorting_engine #(
    parameter int N     = 8,   // Number of elements to sort (N > 0)
    parameter int WIDTH = 8    // Bit-width of each element (WIDTH > 0)
) (
    input  logic                 clk,       // Main clock, all operations on rising edge
    input  logic                 rst,       // Active-high asynchronous reset
    input  logic                 start,     // Active-high pulse: input valid, begin sorting
    input  logic [N*WIDTH-1:0]   in_data,   // Unsorted array (element i at [i*WIDTH +: WIDTH])
    output logic                 done,      // Active-high 1-cycle pulse: out_data valid
    output logic [N*WIDTH-1:0]   out_data   // Sorted array (ascending, index 0 smallest)
);

    // Total number of compare/swap steps: N passes of (N-1) comparisons
    localparam int M = N * (N - 1);

    typedef enum logic [1:0] {
        IDLE     = 2'd0,
        SORTING  = 2'd1,
        DONE_ST  = 2'd2
    } state_t;

    state_t                 state;
    logic [WIDTH-1:0]       arr [N];   // Working array
    int                     cnt;       // Total step counter (0 .. M-1)
    int                     j;         // Adjacent-pair index (0 .. N-2)

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            cnt   <= 0;
            j     <= 0;
            for (int i = 0; i < N; i++) begin
                arr[i] <= '0;
            end
        end
        else begin
            done <= 1'b0;

            case (state)
                IDLE: begin
                    if (start) begin
                        for (int i = 0; i < N; i++) begin
                            arr[i] <= in_data[i*WIDTH +: WIDTH];
                        end
                        cnt   <= 0;
                        j     <= 0;
                        state <= (M == 0) ? DONE_ST : SORTING;
                    end
                end

                SORTING: begin
                    // Compare adjacent elements and swap if out of order
                    if (arr[j] > arr[j+1]) begin
                        arr[j]   <= arr[j+1];
                        arr[j+1] <= arr[j];
                    end

                    // Advance pair index within a pass, wrapping at end of pass
                    if (j == N - 2) begin
                        j <= 0;
                    end
                    else begin
                        j <= j + 1;
                    end

                    cnt <= cnt + 1;

                    // Last compare/swap performed on this edge -> go to DONE
                    if (cnt == M - 1) begin
                        state <= DONE_ST;
                    end
                end

                DONE_ST: begin
                    // Publish sorted array and assert done for one cycle
                    for (int i = 0; i < N; i++) begin
                        out_data[i*WIDTH +: WIDTH] <= arr[i];
                    end
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
