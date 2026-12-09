module sorting_engine #(
    parameter int N     = 8,
    parameter int WIDTH = 8
) (
    input  logic                 clk,
    input  logic                 rst,
    input  logic                 start,
    input  logic [N*WIDTH-1:0]   in_data,
    output logic                 done,
    output logic [N*WIDTH-1:0]   out_data
);

    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        SORTING = 2'b01,
        DONE    = 2'b10
    } state_t;

    localparam int CW = (N > 1) ? $clog2(N) + 1 : 1;

    state_t            state;
    logic [WIDTH-1:0]  arr [0:N-1];
    logic [CW-1:0]     pass_cnt;   // counts passes 0..N-1
    logic [CW-1:0]     idx;        // comparison index 0..N-2

    integer k;

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state    <= IDLE;
            done     <= 1'b0;
            pass_cnt <= '0;
            idx      <= '0;
            for (k = 0; k < N; k = k + 1)
                arr[k] <= '0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    if (start) begin
                        for (k = 0; k < N; k = k + 1)
                            arr[k] <= in_data[k*WIDTH +: WIDTH];
                        pass_cnt <= '0;
                        idx      <= '0;
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE;
                    end
                end

                SORTING: begin
                    if (N > 1) begin
                        for (k = 0; k < N-1; k = k + 1) begin
                            if (idx == k) begin
                                if (arr[k] > arr[k+1]) begin
                                    arr[k]   <= arr[k+1];
                                    arr[k+1] <= arr[k];
                                end
                            end
                        end
                        if (idx == CW'(N-2)) begin
                            idx <= '0;
                            if (pass_cnt == CW'(N-1)) begin
                                state <= DONE;
                            end else begin
                                pass_cnt <= pass_cnt + 1'b1;
                            end
                        end else begin
                            idx <= idx + 1'b1;
                        end
                    end else begin
                        state <= DONE;
                    end
                end

                DONE: begin
                    for (k = 0; k < N; k = k + 1)
                        out_data[k*WIDTH +: WIDTH] <= arr[k];
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
