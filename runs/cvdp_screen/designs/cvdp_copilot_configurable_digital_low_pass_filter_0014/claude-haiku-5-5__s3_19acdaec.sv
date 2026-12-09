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

    // Combinational datapath
    logic signed [2*DATA_WIDTH-1:0] prod_w;
    logic signed [2*DATA_WIDTH-1:0] res1_next;
    logic signed [DATA_WIDTH:0]     b_ext;
    logic signed [DATA_WIDTH:0]     x_sh;
    logic signed [DATA_WIDTH:0]     res2_next;

    always_comb begin
        prod_w    = w_in * x_in;
        res1_next = prod_w >>> 1;

        b_ext     = b_in;          // sign-extended to DATA_WIDTH+1
        x_sh      = x_in >>> 2;    // arithmetic shift, sign-extended
        res2_next = b_ext + x_sh;
    end

    // State register (asynchronous reset)
    always_ff @(posedge clk or posedge reset) begin
        if (reset)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic
    always_comb begin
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

    // Output registers
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            result1 <= '0;
            result2 <= '0;
            done    <= 1'b0;
        end else begin
            if (state == COMPUTE) begin
                result1 <= res1_next;
                result2 <= res2_next;
            end
            done <= (state == DONE);
        end
    end

endmodule
