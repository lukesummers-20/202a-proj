// rtl/hebb_gates.sv
// Hebbian learning rule trainer for 2-input bipolar logic gates (AND/OR/NAND/NOR)
// Contains: gate_target (combinational target generator) and hebbian_rule (Moore FSM)

module gate_target (
    input  logic signed [3:0] x1,
    input  logic signed [3:0] x2,
    input  logic [1:0]        gate_select,
    output logic signed [3:0] target
);
    logic p1, p2;
    logic y;

    // Bipolar to logic: +1 -> 1, -1 -> 0
    assign p1 = (x1 > 4'sd0);
    assign p2 = (x2 > 4'sd0);

    always_comb begin
        case (gate_select)
            2'b00:   y = p1 & p2;          // AND
            2'b01:   y = p1 | p2;          // OR
            2'b10:   y = ~(p1 & p2);       // NAND
            2'b11:   y = ~(p1 | p2);       // NOR
            default: y = 1'b0;
        endcase
    end

    // Target in bipolar form: +1 or -1
    assign target = y ? 4'sb0001 : 4'sb1111;
endmodule


module hebbian_rule (
    input  logic              clk,
    input  logic              rst,          // asynchronous, active LOW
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

    // State encoding
    localparam logic [3:0] S0  = 4'd0;   // Reset / initialize
    localparam logic [3:0] S1  = 4'd1;   // Capture inputs
    localparam logic [3:0] S2  = 4'd2;   // Target for AND
    localparam logic [3:0] S3  = 4'd3;   // Target for OR
    localparam logic [3:0] S4  = 4'd4;   // Target for NAND
    localparam logic [3:0] S5  = 4'd5;   // Target for NOR
    localparam logic [3:0] S6  = 4'd6;   // Select target by gate_select
    localparam logic [3:0] S7  = 4'd7;   // Compute deltas
    localparam logic [3:0] S8  = 4'd8;   // Update weights and bias
    localparam logic [3:0] S9  = 4'd9;   // Iteration loop check
    localparam logic [3:0] S10 = 4'd10;  // Done

    localparam logic [3:0] MAX_ITER_M1 = 4'd3; // 4 training iterations

    logic signed [3:0] x1, x2;
    logic signed [3:0] t_reg;
    logic signed [3:0] t_and, t_or, t_nand, t_nor;
    logic signed [3:0] dw1, dw2, db;
    logic [1:0]        sel_q;
    logic [1:0]        gt_sel;
    logic signed [3:0] gt_out;
    logic [3:0]        iter;

    // Gate target generator: evaluated per gate in states S2..S5
    always_comb begin
        case (present_state)
            S2:      gt_sel = 2'b00;
            S3:      gt_sel = 2'b01;
            S4:      gt_sel = 2'b10;
            S5:      gt_sel = 2'b11;
            default: gt_sel = sel_q;
        endcase
    end

    gate_target u_gate_target (
        .x1         (x1),
        .x2         (x2),
        .gate_select(gt_sel),
        .target     (gt_out)
    );

    // Next-state logic (Moore FSM)
    always_comb begin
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
            S9:      next_state = (iter == MAX_ITER_M1) ? S10 : S1;
            S10:     next_state = start ? S10 : S0;
            default: next_state = S0;
        endcase
    end

    // State actions and datapath registers
    always_ff @(posedge clk or negedge rst) begin
        if (!rst) begin
            present_state <= S0;
            iter          <= 4'd0;
            w1            <= 4'sd0;
            w2            <= 4'sd0;
            bias          <= 4'sd0;
            x1            <= 4'sd0;
            x2            <= 4'sd0;
            sel_q         <= 2'b00;
            t_and         <= 4'sd0;
            t_or          <= 4'sd0;
            t_nand        <= 4'sd0;
            t_nor         <= 4'sd0;
            t_reg         <= 4'sd0;
            dw1           <= 4'sd0;
            dw2           <= 4'sd0;
            db            <= 4'sd0;
        end else begin
            present_state <= next_state;

            case (present_state)
                S0: begin
                    // Step 1: initialize weights, bias and iteration counter
                    w1   <= 4'sd0;
                    w2   <= 4'sd0;
                    bias <= 4'sd0;
                    iter <= 4'd0;
                end

                S1: begin
                    // Step 2a: capture inputs and gate selection
                    x1    <= a;
                    x2    <= b;
                    sel_q <= gate_select;
                end

                S2: t_and  <= gt_out;   // target for AND
                S3: t_or   <= gt_out;   // target for OR
                S4: t_nand <= gt_out;   // target for NAND
                S5: t_nor  <= gt_out;   // target for NOR

                S6: begin
                    // Step 2b: select target for the chosen gate
                    case (sel_q)
                        2'b00:   t_reg <= t_and;
                        2'b01:   t_reg <= t_or;
                        2'b10:   t_reg <= t_nand;
                        2'b11:   t_reg <= t_nor;
                        default: t_reg <= t_and;
                    endcase
                end

                S7: begin
                    // Step 2c: compute deltas
                    dw1 <= 4'(x1 * t_reg);
                    dw2 <= 4'(x2 * t_reg);
                    db  <= t_reg;
                end

                S8: begin
                    // Step 2c: update weights and bias
                    w1   <= w1 + dw1;
                    w2   <= w2 + dw2;
                    bias <= bias + db;
                end

                S9: begin
                    // Loop counter
                    iter <= iter + 4'd1;
                end

                default: ;
            endcase
        end
    end

endmodule
