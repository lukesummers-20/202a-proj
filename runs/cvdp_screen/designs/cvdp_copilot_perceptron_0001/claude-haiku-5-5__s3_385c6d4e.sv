// ============================================================================
// File: rtl/perceptron_gates.sv
// Microcoded perceptron training controller for logic-gate learning
// ============================================================================

// ----------------------------------------------------------------------------
// Gate Target Generator
//   Produces the four target values (indexed by input_index 0..3) for the
//   selected gate type.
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

// ----------------------------------------------------------------------------
// Perceptron Gate Training Controller (microcoded)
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
    // Microcode definition
    // ------------------------------------------------------------------------
    typedef enum logic [2:0] {
        OP_INIT    = 3'd0,  // Action 0: initialize weights/bias/counters
        OP_COMPUTE = 3'd1,  // Action 1: compute y_in and y
        OP_TARGET  = 3'd2,  // Action 2: select target
        OP_UPDATE  = 3'd3,  // Action 3: update weights and bias
        OP_CHECK   = 3'd4,  // Action 4: convergence check
        OP_FINAL   = 3'd5   // Action 5: finalize / prepare next sample or epoch
    } opcode_t;

    typedef struct packed {
        opcode_t     op;
        logic [3:0]  next;
        logic        hold_on_stop;
    } uinstr_t;

    localparam uinstr_t UCODE [0:5] = '{
        '{op: OP_INIT,    next: 4'd1, hold_on_stop: 1'b0}, // 0
        '{op: OP_COMPUTE, next: 4'd2, hold_on_stop: 1'b0}, // 1
        '{op: OP_TARGET,  next: 4'd3, hold_on_stop: 1'b0}, // 2
        '{op: OP_UPDATE,  next: 4'd4, hold_on_stop: 1'b0}, // 3
        '{op: OP_CHECK,   next: 4'd5, hold_on_stop: 1'b0}, // 4
        '{op: OP_FINAL,   next: 4'd1, hold_on_stop: 1'b1}  // 5
    };

    uinstr_t cur_instr;

    always_comb begin
        if (present_addr < 4'd6)
            cur_instr = UCODE[present_addr[2:0]];
        else
            cur_instr = UCODE[0];
    end

    // ------------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------------
    logic signed [7:0] x1_e, x2_e, w1_e, w2_e, b_e, thr_e, neg_thr_e;
    logic signed [7:0] yin_c;
    logic signed [3:0] y_c;

    logic signed [3:0] t1, t2, t3, t4;
    logic signed [3:0] tgt_mux;
    logic signed [3:0] tgt_r;
    logic signed [3:0] y_r;

    logic              fire;
    logic signed [3:0] upd1_c, upd2_c, updb_c;

    logic              stop_r;
    logic              conv_c;

    // Sign extension
    assign x1_e      = {{4{x1[3]}},        x1};
    assign x2_e      = {{4{x2[3]}},        x2};
    assign w1_e      = {{4{percep_w1[3]}}, percep_w1};
    assign w2_e      = {{4{percep_w2[3]}}, percep_w2};
    assign b_e       = {{4{percep_bias[3]}}, percep_bias};
    assign thr_e     = {{4{threshold[3]}}, threshold};
    assign neg_thr_e = -thr_e;

    // Action 1: weighted sum (bias + x1*w1 + x2*w2)
    assign yin_c = b_e + (x1_e * w1_e) + (x2_e * w2_e);

    // Thresholded output: 1 if y_in > thr, -1 if y_in < -thr, else 0
    always_comb begin
        if (yin_c > thr_e)
            y_c = 4'sd1;
        else if (yin_c < neg_thr_e)
            y_c = -4'sd1;
        else
            y_c = 4'sd0;
    end

    // Action 2: target selection
    gate_target u_gate_target (
        .gate_select (gate_select),
        .o_1         (t1),
        .o_2         (t2),
        .o_3         (t3),
        .o_4         (t4)
    );

    always_comb begin
        case (input_index)
            3'd0:    tgt_mux = t1;
            3'd1:    tgt_mux = t2;
            3'd2:    tgt_mux = t3;
            default: tgt_mux = t4;
        endcase
    end

    // Action 3: weight/bias update terms
    assign fire   = learning_rate && (y_r != tgt_r);
    assign upd1_c = fire ? (x1 * tgt_r) : 4'sd0;
    assign upd2_c = fire ? (x2 * tgt_r) : 4'sd0;
    assign updb_c = fire ? tgt_r        : 4'sd0;

    // Action 4: convergence check (evaluated at the end of an epoch)
    assign conv_c = (input_index == 3'd3) &&
                    (percep_w1   == prev_percep_wt_1) &&
                    (percep_w2   == prev_percep_wt_2) &&
                    (percep_bias == prev_percep_bias);

    // ------------------------------------------------------------------------
    // Sequencer and datapath
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            present_addr      <= 4'd0;
            percep_w1         <= 4'sd0;
            percep_w2         <= 4'sd0;
            percep_bias       <= 4'sd0;
            input_index       <= 3'd0;
            y_in              <= 4'sd0;
            y                 <= 4'sd0;
            y_r               <= 4'sd0;
            tgt_r             <= 4'sd0;
            prev_percep_wt_1  <= 4'sd0;
            prev_percep_wt_2  <= 4'sd0;
            prev_percep_bias  <= 4'sd0;
            stop_r            <= 1'b0;
        end else begin
            // Microcode execution
            case (cur_instr.op)
                OP_INIT: begin
                    percep_w1        <= 4'sd0;
                    percep_w2        <= 4'sd0;
                    percep_bias      <= 4'sd0;
                    input_index      <= 3'd0;
                    prev_percep_wt_1 <= 4'sd0;
                    prev_percep_wt_2 <= 4'sd0;
                    prev_percep_bias <= 4'sd0;
                    y_in             <= 4'sd0;
                    y                <= 4'sd0;
                    y_r              <= 4'sd0;
                    tgt_r            <= 4'sd0;
                    stop_r           <= 1'b0;
                end

                OP_COMPUTE: begin
                    y_in  <= yin_c[3:0];
                    y     <= y_c;
                    y_r   <= y_c;
                end

                OP_TARGET: begin
                    tgt_r <= tgt_mux;
                end

                OP_UPDATE: begin
                    percep_w1   <= percep_w1   + upd1_c;
                    percep_w2   <= percep_w2   + upd2_c;
                    percep_bias <= percep_bias + updb_c;
                end

                OP_CHECK: begin
                    if (conv_c)
                        stop_r <= 1'b1;
                end

                OP_FINAL: begin
                    if (!stop_r) begin
                        if (input_index == 3'd3) begin
                            input_index      <= 3'd0;
                            prev_percep_wt_1 <= percep_w1;
                            prev_percep_wt_2 <= percep_w2;
                            prev_percep_bias <= percep_bias;
                        end else begin
                            input_index <= input_index + 3'd1;
                        end
                    end
                end

                default: ;
            endcase

            // Microcode address sequencing
            if (cur_instr.hold_on_stop && stop_r)
                present_addr <= present_addr;
            else
                present_addr <= cur_instr.next;
        end
    end

    assign stop = stop_r;

endmodule
