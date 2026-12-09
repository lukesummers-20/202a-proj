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
    output logic signed [DATA_WIDTH:0]     result2,
    output logic                          done
);

    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        COMPUTE = 2'b01,
        DONE    = 2'b10
    } state_t;

    state_t state, next_state;

    // Next-state logic
    always_comb begin
        next_state = IDLE;
        case (state)
            IDLE: begin
                if (start)
                    next_state = COMPUTE;
                else
                    next_state = IDLE;
            end
            COMPUTE: begin
                next_state = DONE;
            end
            DONE: begin
                next_state = IDLE;
            end
            default: begin
                next_state = IDLE;
            end
        endcase
    end

    // State register
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Output computation registers
    // result1 = (w_in * x_in) >>> 1, result2 = b_in + (x_in >>> 2)
    logic signed [2*DATA_WIDTH-1:0] product_w;
    logic signed [DATA_WIDTH:0]     sum_b;

    always_comb begin
        product_w = $signed(w_in) * $signed(x_in);
        sum_b     = $signed({b_in[DATA_WIDTH-1], b_in})
                  + $signed({{1{x_in[DATA_WIDTH-1]}}, x_in[DATA_WIDTH-1:2]});
    end

    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            result1 <= '0;
            result2 <= '0;
        end
        else if (state == COMPUTE) begin
            result1 <= product_w >>> 1;
            result2 <= sum_b;
        end
    end

    // Done pulse: high for one cycle after the DONE state
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            done <= 1'b0;
        else
            done <= (state == DONE);
    end

endmodule
