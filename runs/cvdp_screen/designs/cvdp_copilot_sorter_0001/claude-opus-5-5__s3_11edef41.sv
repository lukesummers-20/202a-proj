module sorting_engine #(
    parameter int N     = 8,
    parameter int WIDTH = 8
)(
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

    state_t state;

    // Padded by one entry to keep j+1 indexing legal for all N
    logic [WIDTH-1:0] arr [0:N];

    localparam int CW = $clog2(N + 1) + 1;
    logic [CW-1:0] i_cnt;
    logic [CW-1:0] j_cnt;

    // Control / data path (reset applies to control and working regs)
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            i_cnt <= '0;
            j_cnt <= '0;
            for (int k = 0; k <= N; k++) begin
                arr[k] <= '0;
            end
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    if (start) begin
                        for (int k = 0; k < N; k++) begin
                            arr[k] <= in_data[k*WIDTH +: WIDTH];
                        end
                        arr[N] <= '0;
                        i_cnt  <= '0;
                        j_cnt  <= '0;
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE;
                    end
                end

                SORTING: begin
                    // compare and swap adjacent elements
                    if (arr[j_cnt] > arr[j_cnt + 1]) begin
                        arr[j_cnt]     <= arr[j_cnt + 1];
                        arr[j_cnt + 1] <= arr[j_cnt];
                    end

                    if (j_cnt == CW'(N - 2)) begin
                        j_cnt <= '0;
                        if (i_cnt == CW'(N - 1)) begin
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

                default: state <= IDLE;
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
