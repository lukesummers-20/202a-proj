// ============================================================================
// File: rtl/perceptron_gates.sv
// Microcoded perceptron training controller for logic-gate learning
// ============================================================================

// ----------------------------------------------------------------------------
// Gate target generator
// Target order corresponds to input_index 0..3 for inputs
// (1,1), (1,-1), (-1,1), (-1,-1)
// ----------------------------------------------------------------------------
module gate_target (
    input  logic [1:0]        gate_select,
    output logic signed [3:0] o_1,
    output logic signed [3:0] o_2,
    output logic signed [3:0] o_3,
    output logic signed [3:0] o_4
);

    always_comb begin
        case (gate_select)
            2'b00: begin // AND
                o_1 =  4'sd1;
                o_2 = -4'sd1;
                o_3 = -4'sd1;
                o_4 = -4'sd1;
            end
            2'b01: begin // OR
                o_1 =  4'sd1;
                o_2 =  4'sd1;
                o_3 =  4'sd1;
                o_4 = -4'sd1;
            end
            2'b10: begin // NAND (as specified)
                o_1 =  4'sd1;
                o_2 =  4'sd1;
                o_3 =  4'sd1;
                o_4 = -4'sd1;
            end
            2'b11: begin // NOR (as specified)
                o_1 =  4'sd1;
                o_2 = -4'sd1;
                o_3 = -4'sd1;
                o_4 = -4'sd1;
            end
            default: begin
                o_1 =  4'sd1;
                o_2 = -4'sd1;
                o_3 = -4'sd1;
                o_4 = -4'sd1;
            end
        endcase
    end

endmodule

// ----------------------------------------------------------------------------
// Perceptron gate trainer with microcoded control
//
// Microcode ROM (present_addr = micro-instruction):
//   0 : INIT      - zero weights, bias, counters
//   1 : COMPUTE   - y_in = bias + x1*w1 + x2*w2 ; y = thresholded y_in
//                   (also snapshot current weights into prev_* registers)
//   2 : SELECT    - latch target for current input_index
//   3 : UPDATE    - if (y != target) apply learning_rate*x*target updates
//   4 : CHECK     - compare weights against snapshot, count unchanged samples
//   5 : FINALIZE  - advance input_index, raise stop after a full
//                   epoch (4 consecutive samples) with no weight change
// ----------------------------------------------------------------------------
module perceptron_gates (
    input  logic              clk,
    input  logic              rst_n,
    input  logic signed [3:0] x1,
    input  logic signed [3:0] x2,
    input  logic              learning_rate,
    input  logic signed [3:0] threshold,
    input  logic        [1:0] gate_select,

    output logic signed [3:0] percep_w1,
    output logic signed [3:0] percep_w2,
    output logic signed [3:0] percep_bias,
    output logic        [3:0] present_addr,
    output logic              stop,
    output logic        [2:0] input_index,
    output logic signed [3:0] y_in,
    output logic signed [3:0] y,
    output logic signed [3:0] prev_percep_wt_1,
    output logic signed [3:0] prev_percep_wt_2,
    output logic signed [3:0] prev_percep_bias
);

    // ------------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------------
    logic signed [3:0] t1, t2, t3, t4;
    logic signed [3:0] tgt_sel;   // target selected by input_index (combinational)
    logic signed [3:0] tgt_r;     // target latched in action 2

    logic signed [7:0] x1_e, x2_e, w1_e, w2_e, b_e, thr_e;
    logic signed [7:0] p1, p2, sum;
    logic signed [3:0] y_c;
    logic signed [3:0] u1, u2, ub;
    logic              upd_en;
    logic              changed;
    logic        [2:0] nochg_cnt;

    // ------------------------------------------------------------------------
    // Gate target generator
    // ------------------------------------------------------------------------
    gate_target u_gate_target (
        .gate_select (gate_select),
        .o_1         (t1),
        .o_2         (t2),
        .o_3         (t3),
        .o_4         (t4)
    );

    always_comb begin
        case (input_index)
            3'd0:    tgt_sel = t1;
            3'd1:    tgt_sel = t2;
            3'd2:    tgt_sel = t3;
            3'd3:    tgt_sel = t4;
            default: tgt_sel = t1;
        endcase
    end

    // ------------------------------------------------------------------------
    // Output computation (action 1)
    // ------------------------------------------------------------------------
    always_comb begin
        x1_e  = x1;
        x2_e  = x2;
        w1_e  = percep_w1;
        w2_e  = percep_w2;
        b_e   = percep_bias;
        thr_e = threshold;

        p1  = x1_e * w1_e;
        p2  = x2_e * w2_e;
        sum = b_e + p1 + p2;

        if (sum > thr_e)
            y_c = 4'sd1;
        else if (sum < -thr_e)
            y_c = -4'sd1;
        else
            y_c = 4'sd0;
    end

    // ------------------------------------------------------------------------
    // Update computation (action 3)
    // ------------------------------------------------------------------------
    always_comb begin
        upd_en = learning_rate & (y != tgt_r);

        u1 = upd_en ? (x1 * tgt_r) : 4'sd0;
        u2 = upd_en ? (x2 * tgt_r) : 4'sd0;
        ub = upd_en ? tgt_r        : 4'sd0;
    end

    // ------------------------------------------------------------------------
    // Convergence detection (action 4)
    // ------------------------------------------------------------------------
    always_comb begin
        changed = (percep_w1   != prev_percep_wt_1) |
                  (percep_w2   != prev_percep_wt_2) |
                  (percep_bias != prev_percep_bias);
    end

    // ------------------------------------------------------------------------
    // Microcode sequencer and datapath registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            present_addr      <= 4'd0;
            percep_w1         <= 4'sd0;
            percep_w2         <= 4'sd0;
            percep_bias       <= 4'sd0;
            prev_percep_wt_1  <= 4'sd0;
            prev_percep_wt_2  <= 4'sd0;
            prev_percep_bias  <= 4'sd0;
            y_in              <= 4'sd0;
            y                 <= 4'sd0;
            input_index       <= 3'd0;
            tgt_r             <= 4'sd0;
            nochg_cnt         <= 3'd0;
            stop              <= 1'b0;
        end
        else if (!stop) begin
            case (present_addr)
                // Action 0: initialize weights, bias and counters
                4'd0: begin
                    percep_w1        <= 4'sd0;
                    percep_w2        <= 4'sd0;
                    percep_bias      <= 4'sd0;
                    prev_percep_wt_1 <= 4'sd0;
                    prev_percep_wt_2 <= 4'sd0;
                    prev_percep_bias <= 4'sd0;
                    y_in             <= 4'sd0;
                    y                <= 4'sd0;
                    input_index      <= 3'd0;
                    tgt_r            <= 4'sd0;
                    nochg_cnt        <= 3'd0;
                    present_addr     <= 4'd1;
                end

                // Action 1: compute y_in and y; snapshot weights
                4'd1: begin
                    y_in             <= sum[3:0];
                    y                <= y_c;
                    prev_percep_wt_1 <= percep_w1;
                    prev_percep_wt_2 <= percep_w2;
                    prev_percep_bias <= percep_bias;
                    present_addr     <= 4'd2;
                end

                // Action 2: select target for current input
                4'd2: begin
                    tgt_r        <= tgt_sel;
                    present_addr <= 4'd3;
                end

                // Action 3: update weights and bias if y != target
                4'd3: begin
                    percep_w1   <= percep_w1   + u1;
                    percep_w2   <= percep_w2   + u2;
                    percep_bias <= percep_bias + ub;
                    present_addr <= 4'd4;
                end

                // Action 4: convergence check (unchanged sample counter)
                4'd4: begin
                    if (changed)
                        nochg_cnt <= 3'd0;
                    else if (nochg_cnt != 3'd4)
                        nochg_cnt <= nochg_cnt + 3'd1;
                    present_addr <= 4'd5;
                end

                // Action 5: finalize, advance input index, stop if converged
                4'd5: begin
                    input_index <= (input_index == 3'd3) ? 3'd0 : input_index + 3'd1;
                    if (nochg_cnt == 3'd4) begin
                        stop         <= 1'b1;
                        present_addr <= 4'd5;
                    end
                    else begin
                        present_addr <= 4'd1;
                    end
                end

                default: begin
                    present_addr <= 4'd0;
                end
            endcase
        end
    end

endmodule
