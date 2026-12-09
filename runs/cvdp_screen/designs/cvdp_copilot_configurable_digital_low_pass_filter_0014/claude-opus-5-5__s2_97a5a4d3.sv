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

    state_t state, next_state;

    logic signed [2*DATA_WIDTH-1:0] result1_next;
    logic signed [DATA_WIDTH:0]     result2_next;
    logic                           done_next;

    logic signed [2*DATA_WIDTH-1:0] product;
    logic signed [DATA_WIDTH:0]     x_ext;
    logic signed [DATA_WIDTH:0]     b_ext;

    assign product = w_in * x_in;
    assign x_ext   = {{1{x_in[DATA_WIDTH-1]}}, x_in};
    assign b_ext   = {{1{b_in[DATA_WIDTH-1]}}, b_in};

    // Next-state and output logic
    always_comb begin
        next_state   = state;
        result1_next = result1;
        result2_next = result2;
        done_next    = 1'b0;

        case (state)
            IDLE: begin
                if (start)
                    next_state = COMPUTE;
            end
            COMPUTE: begin
                result1_next = product >>> 1;
                result2_next = b_ext + (x_ext >>> 2);
                next_state   = DONE;
            end
            DONE: begin
                done_next  = 1'b1;
                next_state = IDLE;
            end
            default: begin
                next_state = IDLE;
            end
        endcase
    end

    // Sequential logic
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state   <= IDLE;
            result1 <= '0;
            result2 <= '0;
            done    <= 1'b0;
        end else begin
            state   <= next_state;
            result1 <= result1_next;
            result2 <= result2_next;
            done    <= done_next;
        end
    end

endmodule
