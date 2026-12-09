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
    logic [4:0]  cnt;
    logic [63:0] acc;

    // State register
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Datapath: counter and accumulator
    always_ff @(posedge clk or negedge arst_n) begin
        if (!arst_n) begin
            cnt <= '0;
            acc <= 64'd1;
        end
        else begin
            case (state)
                IDLE,
                DONE: begin
                    if (start) begin
                        cnt <= num_in;
                        acc <= 64'd1;
                    end
                end
                BUSY: begin
                    if (cnt > 5'd1)
                        acc <= acc * {59'd0, cnt};
                    cnt <= cnt - 5'd1;
                end
                default: begin
                    cnt <= cnt;
                    acc <= acc;
                end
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
                if (cnt <= 5'd1)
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
