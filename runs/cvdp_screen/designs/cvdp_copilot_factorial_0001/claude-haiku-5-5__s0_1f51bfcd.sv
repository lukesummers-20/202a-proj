// rtl/factorial.sv
// Iterative factorial calculator.
// For an input n, the BUSY state runs for exactly n cycles (multiplying by 1..n),
// then the FSM enters DONE for one cycle, asserting done together with fact.
// Input 0 is handled directly: fact = 1 and done is asserted after one cycle.

module factorial (
    input  logic        clk,
    input  logic        arst_n,
    input  logic [4:0]  num_in,
    input  logic        start,
    output logic        busy,
    output logic [63:0] fact,
    output logic        done
);

    typedef enum logic [1:0] {
        IDLE = 2'b00,
        BUSY = 2'b01,
        DONE = 2'b10
    } state_t;

    state_t      state, next_state;
    logic [4:0]  num_q;   // latched input number
    logic [4:0]  cnt;     // current multiplier (1..num_q)
    logic [63:0] acc;     // running product

    // State register (asynchronous active-low reset)
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Next-state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (start) begin
                    if (num_in == 5'd0)
                        next_state = DONE;
                    else
                        next_state = BUSY;
                end
            end
            BUSY: begin
                if (cnt == num_q)
                    next_state = DONE;
            end
            DONE: begin
                next_state = IDLE;
            end
            default: next_state = IDLE;
        endcase
    end

    // Datapath
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            num_q <= '0;
            cnt   <= '0;
            acc   <= '0;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        num_q <= num_in;
                        cnt   <= 5'd1;
                        acc   <= 64'd1;
                    end
                end
                BUSY: begin
                    acc <= acc * 64'(cnt);
                    if (cnt != num_q)
                        cnt <= cnt + 5'd1;
                end
                default: ;
            endcase
        end
    end

    // Outputs
    assign busy = (state == BUSY);
    assign done = (state == DONE);
    assign fact = acc;

endmodule
