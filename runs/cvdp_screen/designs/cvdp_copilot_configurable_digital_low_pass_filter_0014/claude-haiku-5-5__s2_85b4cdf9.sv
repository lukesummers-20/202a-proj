module fsm_linear_reg #(
    parameter int DATA_WIDTH = 16  // Minimum: 2
) (
    input  logic                         clk,
    input  logic                         reset,   // Asynchronous, active high
    input  logic                         start,
    input  logic signed [DATA_WIDTH-1:0] x_in,
    input  logic signed [DATA_WIDTH-1:0] w_in,
    input  logic signed [DATA_WIDTH-1:0] b_in,
    output logic signed [2*DATA_WIDTH-1:0] result1,
    output logic signed [DATA_WIDTH:0]     result2,
    output logic                         done
);

    // -------------------------------------------------------------------------
    // FSM state definition
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        COMPUTE = 2'b01,
        DONE    = 2'b10
    } state_t;

    state_t state, next_state;

    // -------------------------------------------------------------------------
    // Combinational datapath
    // -------------------------------------------------------------------------
    // result1 = w_in * x_in >>> 1  (full-width product, no overflow)
    logic signed [2*DATA_WIDTH-1:0] prod_full;
    logic signed [2*DATA_WIDTH-1:0] result1_comb;

    // result2 = b_in + (x_in >>> 2)  (sign-extended sum, no overflow)
    logic signed [DATA_WIDTH:0] b_ext;
    logic signed [DATA_WIDTH:0] xs_ext;
    logic signed [DATA_WIDTH:0] result2_comb;

    always_comb begin
        prod_full     = w_in * x_in;             // operands sign-extended to 2*DATA_WIDTH
        result1_comb = prod_full >>> 1;

        b_ext         = b_in;                     // sign-extended to DATA_WIDTH+1
        xs_ext        = x_in >>> 2;               // arithmetic shift, sign-extended
        result2_comb  = b_ext + xs_ext;
    end

    // -------------------------------------------------------------------------
    // Next-state logic
    // -------------------------------------------------------------------------
    always_comb begin
        next_state = state;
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
                next_state = IDLE;  // Invalid state recovery
            end
        endcase
    end

    // -------------------------------------------------------------------------
    // State register (asynchronous reset)
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            state <= IDLE;
        else
            state <= next_state;
    end

    // -------------------------------------------------------------------------
    // Output registers
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            result1 <= '0;
            result2 <= '0;
        end else begin
            case (state)
                IDLE: begin
                    result1 <= '0;
                    result2 <= '0;
                end
                COMPUTE: begin
                    result1 <= result1_comb;
                    result2 <= result2_comb;
                end
                default: begin
                    // Hold computed results
                    result1 <= result1;
                    result2 <= result2;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Done flag: high for one clock cycle while in DONE state
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            done <= 1'b0;
        else
            done <= (state == DONE);
    end

endmodule
