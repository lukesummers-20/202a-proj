module fsm_linear_reg #(
    parameter int DATA_WIDTH = 16
) (
    input  logic                              clk,
    input  logic                              reset,
    input  logic                              start,
    input  logic signed [DATA_WIDTH-1:0]      x_in,
    input  logic signed [DATA_WIDTH-1:0]      w_in,
    input  logic signed [DATA_WIDTH-1:0]      b_in,
    output logic signed [2*DATA_WIDTH-1:0]    result1,
    output logic signed [DATA_WIDTH:0]        result2,
    output logic                              done
);

    typedef enum logic [1:0] {
        IDLE    = 2'b00,
        COMPUTE = 2'b01,
        DONE    = 2'b10
    } state_t;

    state_t state, next_state;

    // Combinational datapath
    logic signed [2*DATA_WIDTH-1:0] prod;
    logic signed [2*DATA_WIDTH-1:0] res1_comb;
    logic signed [DATA_WIDTH:0]     b_ext;
    logic signed [DATA_WIDTH:0]     xs_ext;
    logic signed [DATA_WIDTH:0]     res2_comb;

    assign prod      = w_in * x_in;
    assign res1_comb = prod >>> 1;

    assign b_ext     = b_in;
    assign xs_ext    = x_in >>> 2;
    assign res2_comb = b_ext + xs_ext;

    // State register with asynchronous reset
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            state   <= IDLE;
            result1 <= '0;
            result2 <= '0;
            done    <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    result1 <= '0;
                    result2 <= '0;
                    done    <= 1'b0;
                    if (start)
                        state <= COMPUTE;
                    else
                        state <= IDLE;
                end

                COMPUTE: begin
                    result1 <= res1_comb;
                    result2 <= res2_comb;
                    done    <= 1'b0;
                    state   <= DONE;
                end

                DONE: begin
                    done  <= 1'b1;
                    state <= IDLE;
                end

                default: begin
                    result1 <= '0;
                    result2 <= '0;
                    done    <= 1'b0;
                    state   <= IDLE;
                end
            endcase
        end
    end

endmodule
