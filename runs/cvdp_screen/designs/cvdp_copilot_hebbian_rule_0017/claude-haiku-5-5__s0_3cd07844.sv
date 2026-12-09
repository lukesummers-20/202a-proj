// rtl/hebb_gates.sv
// Hebbian learning rule trainer for bipolar 2-input logic gates (AND/OR/NAND/NOR)
// Moore FSM: 11 states (S0..S10)

// ---------------------------------------------------------------------------
// Gate target submodule
// Bipolar encoding: +1 = 4'b0001, -1 = 4'b1111
// Computes the target for each supported gate from the captured inputs.
// ---------------------------------------------------------------------------
module gate_target (
    input  logic signed [3:0] x1,
    input  logic signed [3:0] x2,
    output logic signed [3:0] t_and,
    output logic signed [3:0] t_or,
    output logic signed [3:0] t_nand,
    output logic signed [3:0] t_nor
);
    localparam logic signed [3:0] POS = 4'b0001; // +1
    localparam logic signed [3:0] NEG = 4'b1111; // -1

    logic p1, p2;
    assign p1 = ~x1[3];  // +1 when sign bit is 0
    assign p2 = ~x2[3];

    assign t_and  = (p1 && p2) ? POS : NEG;
    assign t_or   = (p1 || p2) ? POS : NEG;
    assign t_nand = -t_and;
    assign t_nor  = -t_or;
endmodule

// ---------------------------------------------------------------------------
// Hebbian learning FSM
// ---------------------------------------------------------------------------
module hebbian_rule (
    input  logic              clk,
    input  logic              rst,        // asynchronous, active LOW
    input  logic              start,      // active HIGH
    input  logic signed [3:0] a,
    input  logic signed [3:0] b,
    input  logic        [1:0] gate_select,
    output logic signed [3:0] w1,
    output logic signed [3:0] w2,
    output logic signed [3:0] bias,
    output logic        [3:0] present_state,
    output logic        [3:0] next_state
);

    // State encoding
    localparam logic [3:0] S0  = 4'd0;   // Reset / idle, initialise weights
    localparam logic [3:0] S1  = 4'd1;   // Capture inputs
    localparam logic [3:0] S2  = 4'd2;   // Latch gate select
    localparam logic [3:0] S3  = 4'd3;   // Target: AND
    localparam logic [3:0] S4  = 4'd4;   // Target: OR
    localparam logic [3:0] S5  = 4'd5;   // Target: NAND
    localparam logic [3:0] S6  = 4'd6;   // Target: NOR
    localparam logic [3:0] S7  = 4'd7;   // Compute deltas
    localparam logic [3:0] S8  = 4'd8;   // Update weights and bias
    localparam logic [3:0] S9  = 4'd9;   // Loop over training iterations
    localparam logic [3:0] S10 = 4'd10;  // Return to initial state

    localparam int NUM_ITER = 4;

    // Internal registers
    logic signed [3:0] x1, x2;
    logic        [1:0] gate_q;
    logic signed [3:0] tgt_and_r, tgt_or_r, tgt_nand_r, tgt_nor_r;
    logic signed [3:0] t;
    logic signed [3:0] dw1, dw2, db;
    logic        [3:0] iter;

    // Gate target candidates
    logic signed [3:0] g_and, g_or, g_nand, g_nor;

    gate_target u_gate_target (
        .x1     (x1),
        .x2     (x2),
        .t_and  (g_and),
        .t_or   (g_or),
        .t_nand (g_nand),
        .t_nor  (g_nor)
    );

    // Target selection mux (selected by latched gate)
    always_comb begin
        case (gate_q)
            2'b00:   t = tgt_and_r;
            2'b01:   t = tgt_or_r;
            2'b10:   t = tgt_nand_r;
            2'b11:   t = tgt_nor_r;
            default: t = tgt_and_r;
        endcase
    end

    // Next-state logic (Moore FSM)
    always_comb begin
        next_state = present_state;
        case (present_state)
            S0:      next_state = start ? S1 : S0;
            S1:      next_state = S2;
            S2:      next_state = S3;
            S3:      next_state = S4;
            S4:      next_state = S5;
            S5:      next_state = S6;
            S6:      next_state = S7;
            S7:      next_state = S8;
            S8:      next_state = S9;
            S9:      next_state = (iter == NUM_ITER - 1) ? S10 : S1;
            S10:     next_state = S0;
            default: next_state = S0;
        endcase
    end

    // State register and datapath
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            present_state <= S0;
            w1            <= 4'sd0;
            w2            <= 4'sd0;
            bias          <= 4'sd0;
            x1            <= 4'sd0;
            x2            <= 4'sd0;
            gate_q        <= 2'b00;
            tgt_and_r     <= 4'sd0;
            tgt_or_r      <= 4'sd0;
            tgt_nand_r    <= 4'sd0;
            tgt_nor_r     <= 4'sd0;
            dw1           <= 4'sd0;
            dw2           <= 4'sd0;
            db            <= 4'sd0;
            iter          <= 4'd0;
        end else begin
            present_state <= next_state;

            case (present_state)
                S0: begin
                    if (start) begin
                        // Step 1: initialise weights and bias to zero
                        w1   <= 4'sd0;
                        w2   <= 4'sd0;
                        bias <= 4'sd0;
                        iter <= 4'd0;
                    end
                end

                S1: begin
                    // Step 2a: capture inputs
                    x1 <= a;
                    x2 <= b;
                end

                S2: begin
                    gate_q <= gate_select;
                end

                S3: tgt_and_r  <= g_and;
                S4: tgt_or_r   <= g_or;
                S5: tgt_nand_r <= g_nand;
                S6: tgt_nor_r  <= g_nor;

                S7: begin
                    // Step 2b/2c: compute deltas
                    dw1 <= x1 * t;
                    dw2 <= x2 * t;
                    db  <= t;
                end

                S8: begin
                    // Step 2c: update weights and bias
                    w1   <= w1   + dw1;
                    w2   <= w2   + dw2;
                    bias <= bias + db;
                end

                S9: begin
                    iter <= iter + 4'd1;
                end

                default: ;
            endcase
        end
    end

endmodule
