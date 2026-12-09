module fsm_linear_reg #(
    parameter int DATA_WIDTH = 16  // Minimum: 2
) (
    input  logic                          clk,
    input  logic                          reset,   // Asynchronous, active high
    input  logic                          start,
    input  logic signed [DATA_WIDTH-1:0]  x_in,
    input  logic signed [DATA_WIDTH-1:0]  w_in,
    input  logic signed [DATA_WIDTH-1:0]  b_in,
    output logic signed [2*DATA_WIDTH-1:0] result1,
    output logic signed [DATA_WIDTH:0]    result2,
    output logic                          done
);

    typedef enum logic [1:0] {
        IDLE    = 2'd0,
        COMPUTE = 2'd1,
        DONE    = 2'd2
    } state_t;

    state_t state, next_state;

    // Sign-extended operands for full-width product
    logic signed [2*DATA_WIDTH-1:0] w_ext;
    logic signed [2*DATA_WIDTH-1:0] x_ext_prod;
    logic signed [2*DATA_WIDTH-1:0] prod;

    // Operands for bias-adjusted sum
    logic signed [DATA_WIDTH:0] b_ext;
    logic signed [DATA_WIDTH:0] x_ext_sum;
    logic signed [DATA_WIDTH:0] x_shift;
    logic signed [DATA_WIDTH:0] sum;

    assign w_ext      = {{DATA_WIDTH{w_in[DATA_WIDTH-1]}}, w_in};
    assign x_ext_prod = {{DATA_WIDTH{x_in[DATA_WIDTH-1]}}, x_in};
    assign prod       = w_ext * x_ext_prod;

    assign b_ext      = {b_in[DATA_WIDTH-1], b_in};
    assign x_ext_sum  = {x_in[DATA_WIDTH-1], x_in};
    assign x_shift    = x_ext_sum >>> 2;
    assign sum        = b_ext + x_shift;

    // Next-state logic
    always_comb begin
        case (state)
            IDLE:    next_state = start ? COMPUTE : IDLE;
            COMPUTE: next_state = DONE;
            DONE:    next_state = IDLE;
            default: next_state = IDLE;
        endcase
    end

    // State and datapath registers
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state   <= IDLE;
            result1 <= '0;
            result2 <= '0;
            done    <= 1'b0;
        end else begin
            state <= next_state;
            done  <= 1'b0;

            case (state)
                IDLE: begin
                    result1 <= '0;
                    result2 <= '0;
                end

                COMPUTE: begin
                    result1 <= prod >>> 1;
                    result2 <= sum;
                end

                DONE: begin
                    done <= 1'b1;
                end

                default: begin
                    result1 <= '0;
                    result2 <= '0;
                end
            endcase
        end
    end

endmodule
