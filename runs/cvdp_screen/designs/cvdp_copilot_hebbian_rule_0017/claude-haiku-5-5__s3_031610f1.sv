// rtl/hebb_gates.sv
// Hebbian learning FSM for two-input bipolar logic gates (AND/OR/NAND/NOR).
// Bipolar encoding: +1 = 4'b0001, -1 = 4'b1111.

// ---------------------------------------------------------------------------
// Gate target submodule
// Produces the bipolar target (+1 / -1) for the selected gate.
// ---------------------------------------------------------------------------
module gate_target (
    input  logic       la,          // logical value of input a (1 when a = +1)
    input  logic       lb,          // logical value of input b (1 when b = +1)
    input  logic [1:0] gate_select, // 00:AND 01:OR 10:NAND 11:NOR
    output logic signed [3:0] t     // bipolar target: +1 or -1
);
    logic lo;

    always_comb begin
        case (gate_select)
            2'b00:   lo = la & lb;        // AND
            2'b01:   lo = la | lb;        // OR
            2'b10:   lo = ~(la & lb);     // NAND
            2'b11:   lo = ~(la | lb);     // NOR
            default: lo = 1'b0;
        endcase
        t = lo ? 4'b0001 : 4'b1111;
    end
endmodule

// ---------------------------------------------------------------------------
// Hebbian learning rule Moore FSM
// ---------------------------------------------------------------------------
module hebbian_rule (
    input  logic                clk,
    input  logic                rst,          // asynchronous, active LOW
    input  logic                start,        // active HIGH start
    input  logic signed [3:0]   a,
    input  logic signed [3:0]   b,
    input  logic [1:0]          gate_select,
    output logic signed [3:0]   w1,
    output logic signed [3:0]   w2,
    output logic signed [3:0]   bias,
    output logic [3:0]          present_state,
    output logic [3:0]          next_state
);

    // -----------------------------------------------------------------------
    // State encoding (11 states)
    // -----------------------------------------------------------------------
    localparam logic [3:0] S_RESET       = 4'd0;  // Reset / idle state
    localparam logic [3:0] S_CAPTURE     = 4'd1;  // Capture inputs a, b
    localparam logic [3:0] S_GATE_SEL    = 4'd2;  // Latch gate selector
    localparam logic [3:0] S_DECODE      = 4'd3;  // Decode bipolar inputs to logic bits
    localparam logic [3:0] S_EVAL        = 4'd4;  // Evaluate gate function
    localparam logic [3:0] S_TARGET      = 4'd5;  // Latch target value
    localparam logic [3:0] S_TARGET_HOLD = 4'd6;  // Hold / validate target
    localparam logic [3:0] S_DELTA       = 4'd7;  // Compute deltas
    localparam logic [3:0] S_UPDATE      = 4'd8;  // Update weights and bias
    localparam logic [3:0] S_LOOP        = 4'd9;  // Iteration loop check
    localparam logic [3:0] S_DONE        = 4'd10; // Return to initial state

    localparam logic [2:0] NUM_ITER = 3'd4;       // Number of training iterations

    // -----------------------------------------------------------------------
    // Internal registers
    // -----------------------------------------------------------------------
    logic [3:0]        state;
    logic [3:0]        next_state_c;
    logic signed [3:0] x1, x2;        // captured inputs
    logic [1:0]        gsel;          // latched gate selector
    logic              la, lb;        // logical bits of inputs
    logic signed [3:0] t_gate;        // combinational gate target
    logic signed [3:0] t_raw;         // registered raw target
    logic signed [3:0] t_q;           // stable target
    logic signed [3:0] dw1, dw2, db;  // deltas
    logic [2:0]        iter;          // iteration counter

    // -----------------------------------------------------------------------
    // Gate target submodule instance
    // -----------------------------------------------------------------------
    gate_target u_gate_target (
        .la          (la),
        .lb          (lb),
        .gate_select (gsel),
        .t           (t_gate)
    );

    // -----------------------------------------------------------------------
    // Next-state logic (combinational)
    // -----------------------------------------------------------------------
    always_comb begin
        next_state_c = state;
        case (state)
            S_RESET:       next_state_c = start ? S_CAPTURE : S_RESET;
            S_CAPTURE:     next_state_c = S_GATE_SEL;
            S_GATE_SEL:    next_state_c = S_DECODE;
            S_DECODE:      next_state_c = S_EVAL;
            S_EVAL:        next_state_c = S_TARGET;
            S_TARGET:      next_state_c = S_TARGET_HOLD;
            S_TARGET_HOLD: next_state_c = S_DELTA;
            S_DELTA:       next_state_c = S_UPDATE;
            S_UPDATE:      next_state_c = S_LOOP;
            S_LOOP:        next_state_c = (iter < NUM_ITER) ? S_CAPTURE : S_DONE;
            S_DONE:        next_state_c = S_RESET;
            default:       next_state_c = S_RESET;
        endcase
    end

    // -----------------------------------------------------------------------
    // State and datapath registers
    // -----------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            state <= S_RESET;
            w1    <= 4'sd0;
            w2    <= 4'sd0;
            bias  <= 4'sd0;
            iter  <= 3'd0;
            x1    <= 4'sd0;
            x2    <= 4'sd0;
            gsel  <= 2'b00;
            la    <= 1'b0;
            lb    <= 1'b0;
            t_raw <= 4'sd0;
            t_q   <= 4'sd0;
            dw1   <= 4'sd0;
            dw2   <= 4'sd0;
            db    <= 4'sd0;
        end else begin
            state <= next_state_c;

            case (state)
                S_RESET: begin
                    if (start) begin
                        // Step 1: initialize weights and bias to zero
                        w1   <= 4'sd0;
                        w2   <= 4'sd0;
                        bias <= 4'sd0;
                        iter <= 3'd0;
                    end
                end

                S_CAPTURE: begin
                    // Step 2a: set activation for input units
                    x1 <= a;
                    x2 <= b;
                end

                S_GATE_SEL: begin
                    gsel <= gate_select;
                end

                S_DECODE: begin
                    la <= (x1 > 4'sd0);
                    lb <= (x2 > 4'sd0);
                end

                S_EVAL: begin
                    t_raw <= t_gate;
                end

                S_TARGET: begin
                    // Step 2b: set activation for output unit (y = t)
                    t_q <= t_raw;
                end

                S_TARGET_HOLD: begin
                    // Target held stable for delta computation
                end

                S_DELTA: begin
                    // Step 2c: delta_w = x * t, delta_b = t
                    dw1 <= x1 * t_q;
                    dw2 <= x2 * t_q;
                    db  <= t_q;
                end

                S_UPDATE: begin
                    // w_i(new) = w_i(old) + delta_w, bias(new) = bias(old) + delta_b
                    w1   <= w1 + dw1;
                    w2   <= w2 + dw2;
                    bias <= bias + db;
                    iter <= iter + 3'd1;
                end

                S_LOOP: begin
                    // Iteration control handled by next-state logic
                end

                S_DONE: begin
                    // Trained values are retained at the output
                end

                default: begin
                end
            endcase
        end
    end

    // -----------------------------------------------------------------------
    // Output assignments
    // -----------------------------------------------------------------------
    assign present_state = state;
    assign next_state    = next_state_c;

endmodule
