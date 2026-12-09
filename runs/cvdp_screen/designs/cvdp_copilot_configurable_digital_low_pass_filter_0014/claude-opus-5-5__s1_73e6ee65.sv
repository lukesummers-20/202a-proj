module fsm_linear_reg #(
    parameter int DATA_WIDTH = 16
) (
    input  logic                           clk,
    input  logic                           reset,
    input  logic                           start,
    input  logic signed [DATA_WIDTH-1:0]   x_in,
    input  logic signed [DATA_WIDTH-1:0]   w_in,
    input  logic signed [DATA_WIDTH-1:0]   b_in,
    output logic signed [2*DATA_WIDTH-1:0] result1,
    output logic signed [DATA_WIDTH:0]     result2,
    output logic                           done
);

    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        COMPUTE = 2'b01,
        DONE    = 2'b10
    } state_t;

    state_t current_state, next_state;

    // Combinational computations
    logic signed [2*DATA_WIDTH-1:0] mult_full;
    logic signed [2*DATA_WIDTH-1:0] compute_result1;
    logic signed [DATA_WIDTH:0]     x_ext;
    logic signed [DATA_WIDTH:0]     b_ext;
    logic signed [DATA_WIDTH:0]     compute_result2;

    always_comb begin
        mult_full       = $signed(w_in) * $signed(x_in);
        compute_result1 = mult_full >>> 1;
        x_ext           = {x_in[DATA_WIDTH-1], x_in};
        b_ext           = {b_in[DATA_WIDTH-1], b_in};
        compute_result2 = b_ext + (x_ext >>> 2);
    end

    // State register
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            current_state <= IDLE;
        else
            current_state <= next_state;
    end

    // Next state logic
    always_comb begin
        case (current_state)
            IDLE:    next_state = start ? COMPUTE : IDLE;
            COMPUTE: next_state = DONE;
            DONE:    next_state = IDLE;
            default: next_state = IDLE;
        endcase
    end

    // Output registers
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            result1 <= '0;
            result2 <= '0;
            done    <= 1'b0;
        end else begin
            case (current_state)
                IDLE: begin
                    result1 <= '0;
                    result2 <= '0;
                    done    <= 1'b0;
                end
                COMPUTE: begin
                    result1 <= compute_result1;
                    result2 <= compute_result2;
                    done    <= 1'b0;
                end
                DONE: begin
                    done    <= 1'b1;
                end
                default: begin
                    result1 <= '0;
                    result2 <= '0;
                    done    <= 1'b0;
                end
            endcase
        end
    end

endmodule
