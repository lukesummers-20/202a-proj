// ============================================================================
// Gate target generator
// gate_select: 00=AND, 01=OR, 10=NAND, 11=NOR
// Each output is the bipolar target for input pattern index 0..3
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
                o_1 = 4'sd1;  o_2 = -4'sd1; o_3 = -4'sd1; o_4 = -4'sd1;
            end
            2'b01: begin // OR
                o_1 = 4'sd1;  o_2 = 4'sd1;  o_3 = 4'sd1;  o_4 = -4'sd1;
            end
            2'b10: begin // NAND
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
// Microcoded perceptron trainer for logic gates
//
// Microcode ROM (6 instructions), format {action[2:0], next_addr[3:0]}:
//   addr 0 : ACT0 Initialize weights/bias/counters      -> 1
//   addr 1 : ACT1 Compute y_in and y                    -> 2
//   addr 2 : ACT2 Select target by input_index          -> 3
//   addr 3 : ACT3 Update weights/bias if y != target    -> 4
//   addr 4 : ACT4 Convergence check (zero-update run)   -> 5
//   addr 5 : ACT5 Finalize, advance input_index, stop?  -> 1
//
// Convergence: training stops when four consecutive presentations
// (one full epoch) produce zero weight/bias updates.
// ============================================================================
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

    // ------------------------------------------------------------------
    // Action codes
    // ------------------------------------------------------------------
    localparam logic [2:0] ACT_INIT = 3'd0;
    localparam logic [2:0] ACT_COMP = 3'd1;
    localparam logic [2:0] ACT_TGT  = 3'd2;
    localparam logic [2:0] ACT_UPD  = 3'd3;
    localparam logic [2:0] ACT_CHK  = 3'd4;
    localparam logic [2:0] ACT_FIN  = 3'd5;

    // ------------------------------------------------------------------
    // Internal signals
    // ------------------------------------------------------------------
    logic signed [3:0] o1, o2, o3, o4;
    logic signed [3:0] tsel;
    logic signed [3:0] target_r;
    logic signed [3:0] wt1_update, wt2_update, bias_update;
    logic signed [3:0] upd1_c, upd2_c, updb_c;
    logic              upd_en;
    logic signed [7:0] s_sum;
    logic        [2:0] zero_cnt;
    logic        [6:0] uinstr;
    logic        [2:0] act;
    logic              stop_now;

    // ------------------------------------------------------------------
    // Gate target generator
    // ------------------------------------------------------------------
    gate_target u_gate_target (
        .gate_select (gate_select),
        .o_1         (o1),
        .o_2         (o2),
        .o_3         (o3),
        .o_4         (o4)
    );

    always_comb begin
        case (input_index[1:0])
            2'd0:    tsel = o1;
            2'd1:    tsel = o2;
            2'd2:    tsel = o3;
            default: tsel = o4;
        endcase
    end

    // ------------------------------------------------------------------
    // Microcode ROM
    // ------------------------------------------------------------------
    always_comb begin
        case (present_addr)
            4'd0:    uinstr = {ACT_INIT, 4'd1};
            4'd1:    uinstr = {ACT_COMP, 4'd2};
            4'd2:    uinstr = {ACT_TGT,  4'd3};
            4'd3:    uinstr = {ACT_UPD,  4'd4};
            4'd4:    uinstr = {ACT_CHK,  4'd5};
            4'd5:    uinstr = {ACT_FIN,  4'd1};
            default: uinstr = {ACT_INIT, 4'd0};
        endcase
    end

    assign act = uinstr[6:4];

    // ------------------------------------------------------------------
    // Datapath combinational logic
    // ------------------------------------------------------------------
    // y_in = bias + x1*w1 + x2*w2 (computed in 8 bits to avoid overflow)
    assign s_sum = percep_bias + x1 * percep_w1 + x2 * percep_w2;

    // Update enable: learning enabled and perceptron output differs from target
    assign upd_en = learning_rate && (y != target_r);

    assign upd1_c = upd_en ? (x1 * target_r) : 4'sd0;
    assign upd2_c = upd_en ? (x2 * target_r) : 4'sd0;
    assign updb_c = upd_en ? target_r        : 4'sd0;

    // Convergence: four consecutive zero-update presentations
    assign stop_now = (zero_cnt >= 3'd4);

    // ------------------------------------------------------------------
    // Sequencer / datapath registers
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
            target_r          <= 4'sd0;
            wt1_update        <= 4'sd0;
            wt2_update        <= 4'sd0;
            bias_update       <= 4'sd0;
            zero_cnt          <= 3'd0;
            prev_percep_wt_1  <= 4'sd0;
            prev_percep_wt_2  <= 4'sd0;
            prev_percep_bias  <= 4'sd0;
        end
        else if (!stop) begin
            case (act)
                ACT_INIT: begin
                    percep_w1      <= 4'sd0;
                    percep_w2      <= 4'sd0;
                    percep_bias    <= 4'sd0;
                    prev_percep_wt_1 <= 4'sd0;
                    prev_percep_wt_2 <= 4'sd0;
                    prev_percep_bias <= 4'sd0;
                    wt1_update     <= 4'sd0;
                    wt2_update     <= 4'sd0;
                    bias_update    <= 4'sd0;
                    zero_cnt       <= 3'd0;
                    input_index    <= 3'd0;
                    present_addr   <= uinstr[3:0];
                end

                ACT_COMP: begin
                    y_in <= s_sum[3:0];
                    if (s_sum > threshold)
                        y <= 4'sd1;
                    else if (s_sum < threshold)
                        y <= -4'sd1;
                    else
                        y <= 4'sd0;
                    present_addr <= uinstr[3:0];
                end

                ACT_TGT: begin
                    target_r     <= tsel;
                    present_addr <= uinstr[3:0];
                end

                ACT_UPD: begin
                    wt1_update       <= upd1_c;
                    wt2_update       <= upd2_c;
                    bias_update      <= updb_c;
                    prev_percep_wt_1 <= percep_w1;
                    prev_percep_wt_2 <= percep_w2;
                    prev_percep_bias <= percep_bias;
                    percep_w1        <= percep_w1   + upd1_c;
                    percep_w2        <= percep_w2   + upd2_c;
                    percep_bias      <= percep_bias + updb_c;
                    present_addr     <= uinstr[3:0];
                end

                ACT_CHK: begin
                    if ((wt1_update == 4'sd0) && (wt2_update == 4'sd0) &&
                        (bias_update == 4'sd0)) begin
                        if (zero_cnt < 3'd4)
                            zero_cnt <= zero_cnt + 3'd1;
                    end
                    else begin
                        zero_cnt <= 3'd0;
                    end
                    present_addr <= uinstr[3:0];
                end

                ACT_FIN: begin
                    if (stop_now) begin
                        stop         <= 1'b1;
                        present_addr <= 4'd5;
                    end
                    else begin
                        present_addr <= uinstr[3:0];
                    end
                    if (input_index == 3'd3)
                        input_index <= 3'd0;
                    else
                        input_index <= input_index + 3'd1;
                end

                default: begin
                    present_addr <= uinstr[3:0];
                end
            endcase
        end
    end

endmodule
