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
        IDLE    = 2'd0,
        SORTING = 2'd1,
        DONE    = 2'd2
    } state_t;

    localparam int CW = (N > 2) ? $clog2(N) + 1 : 2;

    state_t               state;
    logic [WIDTH-1:0]     arr [0:N-1];
    logic [CW-1:0]        i_cnt;   // pass counter   (0 .. N-1)
    logic [CW-1:0]        j_cnt;   // compare index  (0 .. N-2)

    // Safe indices for the adjacent pair
    logic [CW-1:0] idx_a, idx_b;
    always_comb begin
        idx_a = j_cnt;
        idx_b = (N > 1) ? (j_cnt + 1'b1) : j_cnt;
        if (idx_b > N-1) idx_b = N-1;
        if (idx_a > N-1) idx_a = N-1;
    end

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
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE;
                    end
                end

                SORTING: begin
                    done <= 1'b0;
                    if (arr[idx_a] > arr[idx_b]) begin
                        arr[idx_a] <= arr[idx_b];
                        arr[idx_b] <= arr[idx_a];
                    end
                    if (j_cnt == N-2) begin
                        j_cnt <= '0;
                        if (i_cnt == N-1) begin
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
                    state <= IDLE;
                    done  <= 1'b0;
                end
            endcase
        end
    end

    // Output register: not reset, updated only on completion of a sort
    always_ff @(posedge clk) begin
        if (!rst && state == DONE) begin
            for (int k = 0; k < N; k++) begin
                out_data[k*WIDTH +: WIDTH] <= arr[k];
            end
        end
    end

endmodule
