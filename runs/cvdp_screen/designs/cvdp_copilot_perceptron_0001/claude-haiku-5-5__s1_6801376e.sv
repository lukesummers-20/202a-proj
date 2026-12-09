// ============================================================================
// Module : gate_target
// Description : Produces the four target values for the selected logic gate.
//               Index order: 0 -> (1,1), 1 -> (1,-1), 2 -> (-1,1), 3 -> (-1,-1)
//               Target values follow the tables given in the design spec.
// ============================================================================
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
            2'b10: begin // NAND (per spec table)
                o_1 =  4'sd1;
                o_2 =  4'sd1;
                o_3 =  4'sd1;
                o_4 = -4'sd1;
            end
            2'b11: begin // NOR (per spec table)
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

// ============================================================================
// Module : perceptron_gates
// Description : Microcoded perceptron training controller.
//
// Microcode (one micro-instruction per clock):
//   ADDR 0 : INIT      - zero weights, bias, counters, history
//   ADDR 1 : COMPUTE   - y_in = bias + x1*w1 + x2*w2 ; y = activation(y_in)
//   ADDR 2 : TARGET    - select target from gate_select and input_index
//   ADDR 3 : UPDATE    - if (y != target) updates = lr * x * target, else 0
//   ADDR 4 : CONVERGE  - count consecutive samples with zero update;
//                        stop after 4 consecutive zero-update samples
//   ADDR 5 : FINALIZE  - snapshot previous weights, apply updates, advance
//                        input_index; held here once stop is asserted
// ============================================================================
module perceptron_gates (
    input  logic                clk,
    input  logic                rst_n,
    input  logic signed [3:0]   x1,
    input  logic signed [3:0]   x2,
    input  logic                learning_rate,
    input  logic signed [3:0]   threshold,
    input  logic [1:0]          gate_select,

    output logic signed [3:0]   percep_w1,
    output logic signed [3:0]   percep_w2,
    output logic signed [3:0]   percep_bias,
    output logic [3:0]          present_addr,
    output logic                stop,
    output logic [2:0]          input_index,
    output logic signed [3:0]   y_in,
    output logic signed [3:0]   y,
    output logic signed [3:0]   prev_percep_wt_1,
    output logic signed [3:0]   prev_percep_wt_2,
    output logic signed [3:0]   prev_percep_bias
);

    // ------------------------------------------------------------------
    // Micro-operation codes
    // ------------------------------------------------------------------
    localparam logic [2:0] OP_INIT     = 3'd0;
    localparam logic [2:0] OP_COMPUTE  = 3'd1;
    localparam logic [2:0] OP_TARGET   = 3'd2;
    localparam logic [2:0] OP_UPDATE   = 3'd3;
    localparam logic [2:0] OP_CONVERGE = 3'd4;
    localparam logic [2:0] OP_FINALIZE = 3'd5;

    // ------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------
    logic signed [3:0] t1, t2, t3, t4;      // gate target table
    logic signed [3:0] tgt;                 // selected target
    logic signed [3:0] sel_target;          // combinational target select
    logic signed [3:0] yin_c;               // combinational weighted sum
    logic signed [3:0] upd_w1, upd_w2, upd_b;
    logic [2:0]        zero_cnt;
    logic [2:0]        op;
    logic [2:0]        rom_next;
    logic [3:0]        next_addr;

    // ------------------------------------------------------------------
    // Helper function : thresholded activation
    // ------------------------------------------------------------------
    function automatic logic signed [3:0] activate(
        input logic signed [3:0] s,
        input logic signed [3:0] th
    );
        logic signed [3:0] neg_th;
        begin
            neg_th = -th;
            if (s > th)
                activate = 4'sd1;
            else if (s < neg_th)
                activate = -4'sd1;
            else
                activate = 4'sd0;
        end
    endfunction

    // ------------------------------------------------------------------
    // Gate target submodule
    // ------------------------------------------------------------------
    gate_target u_gate_target (
        .gate_select (gate_select),
        .o_1         (t1),
        .o_2         (t2),
        .o_3         (t3),
        .o_4         (t4)
    );

    // ------------------------------------------------------------------
    // Target select by input index
    // ------------------------------------------------------------------
    always_comb begin
        case (input_index)
            3'd0:    sel_target = t1;
            3'd1:    sel_target = t2;
            3'd2:    sel_target = t3;
            3'd3:    sel_target = t4;
            default: sel_target = t1;
        endcase
    end

    // ------------------------------------------------------------------
    // Weighted sum : y_in = bias + x1*w1 + x2*w2
    // ------------------------------------------------------------------
    always_comb begin
        yin_c = percep_bias + (x1 * percep_w1) + (x2 * percep_w2);
    end

    // ------------------------------------------------------------------
    // Microcode ROM
    // ------------------------------------------------------------------
    always_comb begin
        case (present_addr)
            4'd0:    begin op = OP_INIT;     rom_next = 3'd1; end
            4'd1:    begin op = OP_COMPUTE;  rom_next = 3'd2; end
            4'd2:    begin op = OP_TARGET;   rom_next = 3'd3; end
            4'd3:    begin op = OP_UPDATE;   rom_next = 3'd4; end
            4'd4:    begin op = OP_CONVERGE; rom_next = 3'd5; end
            4'd5:    begin op = OP_FINALIZE; rom_next = 3'd1; end
            default: begin op = OP_INIT;     rom_next = 3'd0; end
        endcase
    end

    // Hold at FINALIZE once training has stopped
    always_comb begin
        if (op == OP_FINALIZE && stop)
            next_addr = 4'd5;
        else
            next_addr = {1'b0, rom_next};
    end

    // ------------------------------------------------------------------
    // Sequencer and datapath
    // ------------------------------------------------------------------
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
            tgt               <= 4'sd0;
            upd_w1            <= 4'sd0;
            upd_w2            <= 4'sd0;
            upd_b             <= 4'sd0;
            zero_cnt          <= 3'd0;
            prev_percep_wt_1  <= 4'sd0;
            prev_percep_wt_2  <= 4'sd0;
            prev_percep_bias  <= 4'sd0;
        end else begin
            present_addr <= next_addr;

            case (op)
                OP_INIT: begin
                    percep_w1        <= 4'sd0;
                    percep_w2        <= 4'sd0;
                    percep_bias      <= 4'sd0;
                    stop             <= 1'b0;
                    input_index      <= 3'd0;
                    y_in             <= 4'sd0;
                    y                <= 4'sd0;
                    tgt              <= 4'sd0;
                    upd_w1           <= 4'sd0;
                    upd_w2           <= 4'sd0;
                    upd_b            <= 4'sd0;
                    zero_cnt         <= 3'd0;
                    prev_percep_wt_1 <= 4'sd0;
                    prev_percep_wt_2 <= 4'sd0;
                    prev_percep_bias <= 4'sd0;
                end

                OP_COMPUTE: begin
                    y_in <= yin_c;
                    y    <= activate(yin_c, threshold);
                end

                OP_TARGET: begin
                    tgt <= sel_target;
                end

                OP_UPDATE: begin
                    if (y != tgt) begin
                        upd_w1 <= learning_rate ? (x1 * tgt) : 4'sd0;
                        upd_w2 <= learning_rate ? (x2 * tgt) : 4'sd0;
                        upd_b  <= learning_rate ? tgt        : 4'sd0;
                    end else begin
                        upd_w1 <= 4'sd0;
                        upd_w2 <= 4'sd0;
                        upd_b  <= 4'sd0;
                    end
                end

                OP_CONVERGE: begin
                    if ((upd_w1 == 4'sd0) && (upd_w2 == 4'sd0) && (upd_b == 4'sd0)) begin
                        zero_cnt <= zero_cnt + 3'd1;
                        if (zero_cnt == 3'd3)
                            stop <= 1'b1;
                    end else begin
                        zero_cnt <= 3'd0;
                    end
                end

                OP_FINALIZE: begin
                    if (!stop) begin
                        prev_percep_wt_1 <= percep_w1;
                        prev_percep_wt_2 <= percep_w2;
                        prev_percep_bias <= percep_bias;

                        percep_w1   <= percep_w1   + upd_w1;
                        percep_w2   <= percep_w2   + upd_w2;
                        percep_bias <= percep_bias + upd_b;

                        input_index <= (input_index == 3'd3) ? 3'd0 : (input_index + 3'd1);
                    end
                end

                default: begin
                    // no operation
                end
            endcase
        end
    end

endmodule
