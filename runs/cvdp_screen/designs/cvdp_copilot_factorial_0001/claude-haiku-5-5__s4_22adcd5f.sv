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

    state_t          state, next_state;
    logic [4:0]      num_reg;   // latched input number
    logic [4:0]      cnt;       // current multiplier (1..num_reg)
    logic [63:0]     acc;       // running product

    // State register with asynchronous active-low reset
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
            IDLE: if (start)              next_state = BUSY;
            BUSY: if (cnt >= num_reg)     next_state = DONE;
            DONE:                         next_state = IDLE;
            default:                      next_state = IDLE;
        endcase
    end

    // Datapath: latch input, perform one multiplication per BUSY cycle
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            num_reg <= '0;
            cnt     <= '0;
            acc     <= 64'd1;
        end else begin
            case (state)
                IDLE: begin
                    if (start) begin
                        num_reg <= num_in;
                        cnt     <= 5'd1;
                        acc     <= 64'd1;
                    end
                end
                BUSY: begin
                    acc <= acc * {59'd0, cnt};
                    cnt <= cnt + 5'd1;
                end
                DONE: begin
                    // hold result until next start
                end
                default: begin
                    acc <= 64'd1;
                end
            endcase
        end
    end

    // Outputs
    assign busy = (state == BUSY);
    assign done = (state == DONE);
    assign fact = acc;

endmodule
