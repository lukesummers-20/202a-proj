// ============================================================================
// Module    : gate_target
// Description: Generates the four target outputs for the selected logic gate.
//              Input pattern order: (1,1), (1,-1), (-1,1), (-1,-1)
// ============================================================================
module gate_target (
    input  logic [1:0]        gate_select,
    output logic signed [3:0] o_1,
    output logic signed [3:0] o_2,
    output logic signed [3:0] o_3,
    output logic signed [3:0] o_4
);

    always_comb begin
        // Safe defaults (AND) to avoid latches
        o_1 = 4'sd1;
        o_2 = -4'sd1;
        o_3 = -4'sd1;
        o_4 = -4'sd1;

        case (gate_select)
            2'b00: begin // AND
                o_1 = 4'sd1;  o_2 = -4'sd1; o_3 = -4'sd1; o_4 = -4'sd1;
            end
            2'b01: begin // OR
                o_1 = 4'sd1;  o_2 = 4'sd1;  o_3 = 4'sd1;  o_4 = -4'sd1;
            end
            2'b10: begin // NAND (as specified)
                o_1 = 4'sd1;  o_2 = 4'sd1;  o_3 = 4'sd1;  o_4 = -4'sd1;
            end
            2'b11: begin // NOR
                o_1 = 4'sd1;  o_2 = -4'sd1; o_3 = -4'sd1; o_4 = -4'sd1;
            end
            default: begin
                o_1 = 4'sd1;  o_2 = -4'sd1; o_3 = -4'sd1; o_4 = -4'sd1;
            end
        endcase
    end

endmodule


// ============================================================================
// Module    : perceptron_gates
// Description: Microcoded perceptron training controller.
//
// Microcode ROM (one instruction per clock):
//   addr 0 : INIT    - zero weights, bias, counters; input_index = 0
//   addr 1 : COMPUTE - y_in = bias + x1*w1 + x2*w2 ; y = thresholded y_in
//   addr 2 : TARGET  - target = gate target for input_index
//   addr 3 : UPDATE  - snapshot previous weights; if y != target apply
//                      wt_update = lr * x * target, bias_update = lr * target
//   addr 4 : CHECK   - count consecutive samples with zero updates;
//                      stop after a full epoch (4 samples) with no update
//   addr 5 : FINAL   - advance input_index (mod 4) and loop to addr 1,
//                      or hold here once stop is asserted
// ============================================================================
module perceptron_gates (
    input  logic              clk,
    input  logic              rst_n,
    input  logic signed [3:0] x1,
    input  logic signed [3:0] x2,
    input  logic              learning_rate,
    input  logic signed [3:0] threshold,
    input  logic [1:0]        gate_select,
    output logic signed [3:0] percep_w1,
    output logic signed [3:0] percep_w2,
    output logic signed [3:0] percep_bias,
    output logic [3:0]        present_addr,
    output logic              stop,
    output logic [2:0]        input_index,
    output logic signed [3:0] y_in,
    output logic signed [3:0] y,
    output logic signed [3:0] prev_percep_wt_1,
    output logic signed [3:0] prev_percep_wt_2,
    output logic signed [3:0] prev_percep_bias
);

    // ------------------------------------------------------------------------
    // Microcode definitions
    // ------------------------------------------------------------------------
    localparam logic [2:0] OP_INIT    = 3'd0;
    localparam logic [2:0] OP_COMPUTE = 3'd1;
    localparam logic [2:0] OP_TARGET  = 3'd2;
    localparam logic [2:0] OP_UPDATE  = 3'd3;
    localparam logic [2:0] OP_CHECK   = 3'd4;
    localparam logic [2:0] OP_FINAL   = 3'd5;

    typedef struct packed {
        logic [2:0] op;
        logic [3:0] next;
    } ucode_t;

    function automatic ucode_t ucode_rom (input logic [3:0] addr);
        ucode_t entry;
        case (addr)
            4'd0:    begin entry.op = OP_INIT;    entry.next = 4'd1; end
            4'd1:    begin entry.op = OP_COMPUTE; entry.next = 4'd2; end
            4'd2:    begin entry.op = OP_TARGET;  entry.next = 4'd3; end
            4'd3:    begin entry.op = OP_UPDATE;  entry.next = 4'd4; end
            4'd4:    begin entry.op = OP_CHECK;   entry.next = 4'd5; end
            4'd5:    begin entry.op = OP_FINAL;   entry.next = 4'd1; end
            default: begin entry.op = OP_INIT;    entry.next = 4'd0; end
        endcase
        return entry;
    endfunction

    ucode_t uins;
    assign uins = ucode_rom(present_addr);

    // ------------------------------------------------------------------------
    // Gate target generation
    // ------------------------------------------------------------------------
    logic signed [3:0] g1, g2, g3, g4;

    gate_target u_gate_target (
        .gate_select (gate_select),
        .o_1         (g1),
        .o_2         (g2),
        .o_3         (g3),
        .o_4         (g4)
    );

    // ------------------------------------------------------------------------
    // Internal registers
    // ------------------------------------------------------------------------
    logic signed [3:0] target;          // selected target (registered)
    logic signed [3:0] upd_w1;          // last applied weight-1 update
    logic signed [3:0] upd_w2;          // last applied weight-2 update
    logic signed [3:0] upd_b;           // last applied bias update
    logic [2:0]        zero_cnt;        // consecutive zero-update samples

    // ------------------------------------------------------------------------
    // Combinational datapath
    // ------------------------------------------------------------------------
    logic signed [3:0] sum_c;
    logic signed [3:0] y_c;
    logic signed [3:0] tgt_c;
    logic signed [3:0] wt1_upd_c, wt2_upd_c, bias_upd_c;
    logic              mismatch;
    logic              all_zero;

    always_comb begin
        // Weighted sum: bias + x1*w1 + x2*w2
        sum_c = percep_bias + (x1 * percep_w1) + (x2 * percep_w2);

        // Thresholded output: 1 / 0 / -1
        if (sum_c > threshold)
            y_c = 4'sd1;
        else if (sum_c < -threshold)
            y_c = -4'sd1;
        else
            y_c = 4'sd0;

        // Target selection by input index
        case (input_index)
            3'd0:    tgt_c = g1;
            3'd1:    tgt_c = g2;
            3'd2:    tgt_c = g3;
            default: tgt_c = g4;
        endcase

        // Update computation (only when output differs from target)
        mismatch = (y != target);

        if (mismatch && learning_rate) begin
            wt1_upd_c  = x1 * target;
            wt2_upd_c  = x2 * target;
            bias_upd_c = target;
        end
        else begin
            wt1_upd_c  = 4'sd0;
            wt2_upd_c  = 4'sd0;
            bias_upd_c = 4'sd0;
        end

        all_zero = (upd_w1 == 4'sd0) && (upd_w2 == 4'sd0) && (upd_b == 4'sd0);
    end

    // ------------------------------------------------------------------------
    // Sequencer and datapath registers
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            present_addr      <= 4'd0;
            percep_w1         <= 4'sd0;
            percep_w2         <= 4'sd0;
            percep_bias       <= 4'sd0;
            stop              <= 1'b0;
            input_index       <= 3'd0;
            y_in              <= 4'sd0;
            y                 <= 4'sd0;
            prev_percep_wt_1  <= 4'sd0;
            prev_percep_wt_2  <= 4'sd0;
            prev_percep_bias  <= 4'sd0;
            target            <= 4'sd0;
            upd_w1            <= 4'sd0;
            upd_w2            <= 4'sd0;
            upd_b             <= 4'sd0;
            zero_cnt          <= 3'd0;
        end
        else begin
            // Microcode sequencing: hold at FINAL once training has stopped
            if (uins.op == OP_FINAL && stop)
                present_addr <= 4'd5;
            else
                present_addr <= uins.next;

            case (uins.op)
                OP_INIT: begin
                    percep_w1        <= 4'sd0;
                    percep_w2        <= 4'sd0;
                    percep_bias      <= 4'sd0;
                    stop             <= 1'b0;
                    input_index      <= 3'd0;
                    y_in             <= 4'sd0;
                    y                <= 4'sd0;
                    prev_percep_wt_1 <= 4'sd0;
                    prev_percep_wt_2 <= 4'sd0;
                    prev_percep_bias <= 4'sd0;
                    target           <= 4'sd0;
                    upd_w1           <= 4'sd0;
                    upd_w2           <= 4'sd0;
                    upd_b            <= 4'sd0;
                    zero_cnt         <= 3'd0;
                end

                OP_COMPUTE: begin
                    y_in <= sum_c;
                    y    <= y_c;
                end

                OP_TARGET: begin
                    target <= tgt_c;
                end

                OP_UPDATE: begin
                    // Snapshot current weights as "previous iteration" values
                    prev_percep_wt_1 <= percep_w1;
                    prev_percep_wt_2 <= percep_w2;
                    prev_percep_bias <= percep_bias;

                    // Record applied updates for convergence check
                    upd_w1  <= wt1_upd_c;
                    upd_w2  <= wt2_upd_c;
                    upd_b   <= bias_upd_c;

                    // Apply updates
                    percep_w1   <= percep_w1   + wt1_upd_c;
                    percep_w2   <= percep_w2   + wt2_upd_c;
                    percep_bias <= percep_bias + bias_upd_c;
                end

                OP_CHECK: begin
                    // Count consecutive samples with no weight/bias change.
                    // Four consecutive zero-update samples cover a full epoch
                    // with unchanged weights -> training has converged.
                    if (all_zero)
                        zero_cnt <= zero_cnt + 3'd1;
                    else
                        zero_cnt <= 3'd0;

                    stop <= all_zero && (zero_cnt == 3'd3);
                end

                OP_FINAL: begin
                    if (!stop) begin
                        if (input_index == 3'd3)
                            input_index <= 3'd0;
                        else
                            input_index <= input_index + 3'd1;
                    end
                end

                default: begin
                    // No operation
                end
            endcase
        end
    end

endmodule
