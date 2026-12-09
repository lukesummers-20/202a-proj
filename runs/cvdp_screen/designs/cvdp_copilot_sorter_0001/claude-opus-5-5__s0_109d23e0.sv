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

    localparam int CW = (N > 1) ? $clog2(N) + 1 : 1;

    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        SORTING = 2'd1,
        DONE    = 2'd2
    } state_t;

    state_t state;

    logic [WIDTH-1:0] arr [0:N-1];
    logic [CW-1:0]    i_cnt;   // pass counter
    logic [CW-1:0]    j_cnt;   // comparison index within pass

    // Safe index for neighbor element
    logic [CW-1:0] j_nxt;
    assign j_nxt = ((j_cnt + 1) < N) ? (j_cnt + 1) : j_cnt;

    // Async reset for state machine / control
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            i_cnt <= '0;
            j_cnt <= '0;
            for (int k = 0; k < N; k++) begin
                arr[k] <= '0;
            end
        end else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        for (int k = 0; k < N; k++) begin
                            arr[k] <= in_data[k*WIDTH +: WIDTH];
                        end
                        i_cnt <= '0;
                        j_cnt <= '0;
                        state <= (N > 1) ? SORTING : DONE;
                    end
                end

                SORTING: begin
                    done <= 1'b0;
                    if (arr[j_cnt] > arr[j_nxt]) begin
                        arr[j_cnt] <= arr[j_nxt];
                        arr[j_nxt] <= arr[j_cnt];
                    end
                    if (j_cnt == CW'(N-2)) begin
                        j_cnt <= '0;
                        if (i_cnt == CW'(N-1)) begin
                            i_cnt <= '0;
                            state <= DONE;
                        end else begin
                            i_cnt <= i_cnt + 1'b1;
                        end
                    end else begin
                        j_cnt <= j_cnt + 1'b1;
                    end
                end

                DONE: begin
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: begin
                    done  <= 1'b0;
                    state <= IDLE;
                end
            endcase
        end
    end

    // Output register: not reset, updated only on completion
    always_ff @(posedge clk) begin
        if (!rst && state == DONE) begin
            for (int k = 0; k < N; k++) begin
                out_data[k*WIDTH +: WIDTH] <= arr[k];
            end
        end
    end

endmodule
