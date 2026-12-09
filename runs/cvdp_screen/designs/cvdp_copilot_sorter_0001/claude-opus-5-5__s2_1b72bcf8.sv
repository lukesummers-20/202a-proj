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
    logic [CW-1:0]    pass_cnt;   // pass index i
    logic [CW-1:0]    cmp_idx;    // comparison index j

    // Control FSM (asynchronously reset)
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state    <= IDLE;
            pass_cnt <= '0;
            cmp_idx  <= '0;
            done     <= 1'b0;
        end else begin
            done <= 1'b0;
            case (state)
                IDLE: begin
                    if (start) begin
                        pass_cnt <= '0;
                        cmp_idx  <= '0;
                        if (N > 1)
                            state <= SORTING;
                        else
                            state <= DONE;
                    end
                end
                SORTING: begin
                    if (cmp_idx == CW'(N-2)) begin
                        cmp_idx <= '0;
                        if (pass_cnt == CW'(N-1)) begin
                            pass_cnt <= '0;
                            state    <= DONE;
                        end else begin
                            pass_cnt <= pass_cnt + 1'b1;
                        end
                    end else begin
                        cmp_idx <= cmp_idx + 1'b1;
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

    // Datapath: working array (no reset needed)
    always_ff @(posedge clk) begin
        if (state == IDLE && start) begin
            for (int k = 0; k < N; k++)
                arr[k] <= in_data[k*WIDTH +: WIDTH];
        end else if (state == SORTING) begin
            if (N > 1) begin
                for (int k = 0; k < N-1; k++) begin
                    if (cmp_idx == CW'(k)) begin
                        if (arr[k] > arr[k+1]) begin
                            arr[k]   <= arr[k+1];
                            arr[k+1] <= arr[k];
                        end
                    end
                end
            end
        end
    end

    // Output register: left uninitialized at reset, updated only on completion
    always_ff @(posedge clk) begin
        if (state == DONE) begin
            for (int k = 0; k < N; k++)
                out_data[k*WIDTH +: WIDTH] <= arr[k];
        end
    end

endmodule
