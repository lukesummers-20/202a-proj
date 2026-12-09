// rtl/factorial.sv
// Iterative factorial calculator.
// For an input n, the BUSY state runs for n cycles (minimum 1 cycle for n = 0 or 1),
// multiplying the accumulator by 1, 2, ..., n. The result is presented on `fact`
// together with a one-cycle `done` pulse in the DONE state.
// Note: 64-bit result holds correct values up to 20! (21! and above overflow 64 bits).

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
    logic [4:0]  num_reg;   // latched input number
    logic [4:0]  cnt;       // current multiplier (1..num_reg)
    logic [63:0] acc;       // running product

    // State register with asynchronous active-low reset
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Datapath: latch input, step the multiplication
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            num_reg <= '0;
            cnt     <= '0;
            acc     <= 64'd1;
        end else begin
            case (state)
                IDLE, DONE: begin
                    if (start) begin
                        num_reg <= num_in;
                        cnt     <= 5'd1;
                        acc     <= 64'd1;
                    end
                end
                BUSY: begin
                    acc <= acc * {59'd0, cnt};
                    if (cnt < num_reg)
                        cnt <= cnt + 5'd1;
                end
                default: ;
            endcase
        end
    end

    // Next-state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (start)
                    next_state = BUSY;
            end
            BUSY: begin
                if (cnt >= num_reg)
                    next_state = DONE;
            end
            DONE: begin
                if (start)
                    next_state = BUSY;
                else
                    next_state = IDLE;
            end
            default: next_state = IDLE;
        endcase
    end

    // Outputs
    assign busy = (state == BUSY);
    assign done = (state == DONE);
    assign fact = acc;

endmodule
