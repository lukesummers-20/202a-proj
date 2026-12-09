// rtl/hebb_gates.sv
// Hebbian learning rule trainer for 2-input bipolar logic gates (AND/OR/NAND/NOR)
// Moore FSM with 11 states (S0..S10)

// ---------------------------------------------------------------------------
// Gate target submodule
// Bipolar encoding: +1 (4'b0001) = logic TRUE, -1 (4'b1111) = logic FALSE
// Logic value of an input is TRUE when the input is positive (sign bit = 0).
// ---------------------------------------------------------------------------
module gate_target (
    input  logic [1:0]        sel,   // 00:AND 01:OR 10:NAND 11:NOR
    input  logic signed [3:0] x1,
    input  logic signed [3:0] x2,
    output logic signed [3:0] t      // bipolar target: +1 or -1
);
    logic a_bit, b_bit, y;

    assign a_bit = ~x1[3];   // +1 -> 1, -1 -> 0
    assign b_bit = ~x2[3];

    always_comb begin
        case (sel)
            2'b00:   y = a_bit & b_bit;          // AND
            2'b01:   y = a_bit | b_bit;          // OR
            2'b10:   y = ~(a_bit & b_bit);       // NAND
            2'b11:   y = ~(a_bit | b_bit);       // NOR
            default: y = 1'b0;
        endcase
    end

    assign t = y ? 4'sd1 : -4'sd1;
endmodule

// ---------------------------------------------------------------------------
// Hebbian rule trainer
// ---------------------------------------------------------------------------
module hebbian_rule #(
    parameter int N_ITER = 4          // number of training iterations
) (
    input  logic              clk,
    input  logic              rst,            // asynchronous, active LOW
    input  logic              start,          // active HIGH: start training
    input  logic signed [3:0] a,
    input  logic signed [3:0] b,
    input  logic [1:0]        gate_select,
    output logic signed [3:0] w1,
    output logic signed [3:0] w2,
    output logic signed [3:0] bias,
    output logic [3:0]        present_state,
    output logic [3:0]        next_state
);

    // State encoding
    localparam logic [3:0] S0  = 4'd0;   // Reset / idle, weight init on start
    localparam logic [3:0] S1  = 4'd1;   // Capture inputs
    localparam logic [3:0] S2  = 4'd2;   // Latch gate select
    localparam logic [3:0] S3  = 4'd3;   // Assign target from gate
    localparam logic [3:0] S4  = 4'd4;   // Target validity check
    localparam logic [3:0] S5  = 4'd5;   // Input validity check
    localparam logic [3:0] S6  = 4'd6;   // Target settle / lock
    localparam logic [3:0] S7  = 4'd7;   // Compute deltas
    localparam logic [3:0] S8  = 4'd8;   // Update weights and bias
    localparam logic [3:0] S9  = 4'd9;   // Iteration loop
    localparam logic [3:0] S10 = 4'd10;  // Return to initial state

    // Internal registers
    logic signed [3:0] x1, x2;           // captured inputs
    logic signed [3:0] t_reg;            // target
    logic signed [3:0] dw1, dw2, db;     // deltas
    logic [1:0]        gsel;             // latched gate select
    logic [3:0]        iter;             // iteration counter
    logic              tvalid, xvalid;   // validity flags
    logic signed [3:0] t_comb;           // combinational target from gate_target

    gate_target u_gate_target (
        .sel (gsel),
        .x1  (x1),
        .x2  (x2),
        .t   (t_comb)
    );

    // Next-state logic (Moore FSM)
    always_comb begin
        next_state = present_state;
        case (present_state)
            S0:      if (start) next_state = S1;
            S1:      next_state = S2;
            S2:      next_state = S3;
            S3:      next_state = S4;
            S4:      next_state = S5;
            S5:      next_state = S6;
            S6:      next_state = S7;
            S7:      next_state = S8;
            S8:      next_state = S9;
            S9:      next_state = ((iter + 4'd1) < N_ITER) ? S1 : S10;
            S10:     next_state = S0;
            default: next_state = S0;
        endcase
    end

    // State register and datapath
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            present_state <= S0;
            w1       <= '0;
            w2       <= '0;
            bias     <= '0;
            x1       <= '0;
            x2       <= '0;
            t_reg    <= '0;
            dw1      <= '0;
            dw2      <= '0;
            db       <= '0;
            gsel     <= '0;
            iter     <= '0;
            tvalid   <= 1'b0;
            xvalid   <= 1'b0;
        end else begin
            present_state <= next_state;

            case (present_state)
                S0: begin
                    // Step 1: initialize weights and bias to zero on start
                    if (start) begin
                        w1   <= '0;
                        w2   <= '0;
                        bias <= '0;
                        iter <= '0;
                    end
                end

                S1: begin
                    // Step 2a: capture inputs
                    x1 <= a;
                    x2 <= b;
                end

                S2: begin
                    // Latch gate selector
                    gsel <= gate_select;
                end

                S3: begin
                    // Assign target from selected gate
                    t_reg <= t_comb;
                end

                S4: begin
                    // Target must be bipolar (+1 / -1)
                    tvalid <= (t_reg == 4'sd1) || (t_reg == -4'sd1);
                end

                S5: begin
                    // Inputs must be bipolar (+1 / -1)
                    xvalid <= ((x1 == 4'sd1) || (x1 == -4'sd1)) &&
                              ((x2 == 4'sd1) || (x2 == -4'sd1));
                end

                S6: begin
                    // Target settle / hold
                end

                S7: begin
                    // Step 2c: compute deltas
                    dw1 <= x1 * t_reg;
                    dw2 <= x2 * t_reg;
                    db  <= t_reg;
                end

                S8: begin
                    // Update weights and bias (only for valid samples)
                    if (tvalid && xvalid) begin
                        w1   <= w1   + dw1;
                        w2   <= w2   + dw2;
                        bias <= bias + db;
                    end
                end

                S9: begin
                    // Advance iteration counter
                    iter <= iter + 4'd1;
                end

                default: ;
            endcase
        end
    end

endmodule
