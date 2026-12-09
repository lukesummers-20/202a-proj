// File: rtl/hebb_gates.sv
// Hebbian learning rule FSM with gate target submodule (bipolar encoding)

// ---------------------------------------------------------------------------
// Gate target submodule
// Inputs : x1b, x2b  -> logic value of each input (1 = positive, 0 = negative)
//          gate_select -> 00:AND, 01:OR, 10:NAND, 11:NOR
// Output : target     -> bipolar target (+1 for logic TRUE, -1 for logic FALSE)
// ---------------------------------------------------------------------------
module gate_target (
    input  logic              x1b,
    input  logic              x2b,
    input  logic [1:0]        gate_select,
    output logic signed [3:0] target
);
    logic r;

    always_comb begin
        case (gate_select)
            2'b00:   r = x1b & x2b;          // AND
            2'b01:   r = x1b | x2b;          // OR
            2'b10:   r = ~(x1b & x2b);       // NAND
            2'b11:   r = ~(x1b | x2b);       // NOR
            default: r = 1'b0;
        endcase
        target = r ? 4'sd1 : -4'sd1;
    end
endmodule

// ---------------------------------------------------------------------------
// Hebbian learning rule Moore FSM
// ---------------------------------------------------------------------------
module hebbian_rule (
    input  logic              clk,
    input  logic              rst,            // asynchronous, active low
    input  logic              start,
    input  logic signed [3:0] a,
    input  logic signed [3:0] b,
    input  logic [1:0]        gate_select,
    output logic signed [3:0] w1,
    output logic signed [3:0] w2,
    output logic signed [3:0] bias,
    output logic [3:0]        present_state,
    output logic [3:0]        next_state
);

    // -----------------------------------------------------------------------
    // State encoding (11 states)
    // -----------------------------------------------------------------------
    localparam logic [3:0] S_RESET    = 4'd0;   // Reset / idle
    localparam logic [3:0] S_CAPTURE  = 4'd1;   // Capture inputs
    localparam logic [3:0] S_GATE_SEL = 4'd2;   // Decode gate selection
    localparam logic [3:0] S_TGT_AND  = 4'd3;   // Assign target (AND)
    localparam logic [3:0] S_TGT_OR   = 4'd4;   // Assign target (OR)
    localparam logic [3:0] S_TGT_NAND = 4'd5;   // Assign target (NAND)
    localparam logic [3:0] S_TGT_NOR  = 4'd6;   // Assign target (NOR)
    localparam logic [3:0] S_DELTA    = 4'd7;   // Compute deltas
    localparam logic [3:0] S_UPDATE   = 4'd8;   // Update weights and bias
    localparam logic [3:0] S_LOOP     = 4'd9;   // Loop over training iterations
    localparam logic [3:0] S_DONE     = 4'd10;  // Return to initial state

    localparam int NUM_ITER = 4;

    // -----------------------------------------------------------------------
    // Internal registers
    // -----------------------------------------------------------------------
    logic signed [3:0] x1, x2;     // captured inputs
    logic signed [3:0] t;          // target
    logic signed [3:0] dw1, dw2;   // weight deltas
    logic signed [3:0] db;         // bias delta
    logic [1:0]        iter;       // training iteration counter

    logic              x1b, x2b;   // logic values of inputs
    logic signed [3:0] tgt_out;    // target from gate_target submodule

    assign x1b = ~x1[3];           // non-negative -> logic 1
    assign x2b = ~x2[3];

    gate_target u_gate_target (
        .x1b        (x1b),
        .x2b        (x2b),
        .gate_select(gate_select),
        .target     (tgt_out)
    );

    // -----------------------------------------------------------------------
    // Next-state logic (combinational, Moore)
    // -----------------------------------------------------------------------
    always_comb begin
        case (present_state)
            S_RESET:    next_state = start ? S_CAPTURE : S_RESET;
            S_CAPTURE:  next_state = S_GATE_SEL;
            S_GATE_SEL: begin
                case (gate_select)
                    2'b00:   next_state = S_TGT_AND;
                    2'b01:   next_state = S_TGT_OR;
                    2'b10:   next_state = S_TGT_NAND;
                    default: next_state = S_TGT_NOR;
                endcase
            end
            S_TGT_AND,
            S_TGT_OR,
            S_TGT_NAND,
            S_TGT_NOR:  next_state = S_DELTA;
            S_DELTA:    next_state = S_UPDATE;
            S_UPDATE:   next_state = S_LOOP;
            S_LOOP:     next_state = (iter == NUM_ITER-1) ? S_DONE : S_CAPTURE;
            S_DONE:     next_state = S_RESET;
            default:    next_state = S_RESET;
        endcase
    end

    // -----------------------------------------------------------------------
    // State register and datapath
    // -----------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            present_state <= S_RESET;
            w1   <= 4'sd0;
            w2   <= 4'sd0;
            bias <= 4'sd0;
            x1   <= 4'sd0;
            x2   <= 4'sd0;
            t    <= 4'sd0;
            dw1  <= 4'sd0;
            dw2  <= 4'sd0;
            db   <= 4'sd0;
            iter <= 2'd0;
        end else begin
            present_state <= next_state;

            case (present_state)
                S_RESET: begin
                    if (start) begin
                        // Step 1: initialize weights and bias to zero
                        w1   <= 4'sd0;
                        w2   <= 4'sd0;
                        bias <= 4'sd0;
                        iter <= 2'd0;
                    end
                end

                S_CAPTURE: begin
                    // Step 2a: capture inputs into x registers
                    x1 <= a;
                    x2 <= b;
                end

                S_GATE_SEL: begin
                    // Gate decode handled by next-state logic
                end

                S_TGT_AND,
                S_TGT_OR,
                S_TGT_NAND,
                S_TGT_NOR: begin
                    // Step 2b: set output (target) from gate_target submodule
                    t <= tgt_out;
                end

                S_DELTA: begin
                    // delta_w = x * t, delta_b = t
                    dw1 <= x1 * t;
                    dw2 <= x2 * t;
                    db  <= t;
                end

                S_UPDATE: begin
                    // Step 2c: w(new) = w(old) + delta_w, bias(new) = bias(old) + delta_b
                    w1   <= w1   + dw1;
                    w2   <= w2   + dw2;
                    bias <= bias + db;
                end

                S_LOOP: begin
                    iter <= iter + 2'd1;
                end

                S_DONE: begin
                    // Training complete; outputs hold trained values
                end

                default: ;
            endcase
        end
    end

endmodule
