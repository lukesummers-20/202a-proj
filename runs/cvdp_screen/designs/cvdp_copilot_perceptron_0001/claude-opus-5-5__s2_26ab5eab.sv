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

   // ------------------------------------------------------------------
   // Microcode ROM : [7:4] next address, [3:0] train action
   // ------------------------------------------------------------------
   logic [7:0] microcode_rom [0:5];
   logic [7:0] microinstruction;
   logic [3:0] next_addr;
   logic [3:0] train_action;

   always_comb begin
      microcode_rom[0] = {4'd1, 4'd0}; // init        -> compute
      microcode_rom[1] = {4'd2, 4'd1}; // compute     -> target
      microcode_rom[2] = {4'd3, 4'd2}; // target      -> update
      microcode_rom[3] = {4'd4, 4'd3}; // update      -> compare
      microcode_rom[4] = {4'd5, 4'd4}; // compare     -> finalize
      microcode_rom[5] = {4'd1, 4'd5}; // finalize    -> compute (next sample)
   end

   always_comb begin
      if (present_addr <= 4'd5)
         microinstruction = microcode_rom[present_addr];
      else
         microinstruction = {4'd0, 4'd0};
      next_addr    = microinstruction[7:4];
      train_action = microinstruction[3:0];
   end

   // ------------------------------------------------------------------
   // Gate targets
   // ------------------------------------------------------------------
   logic signed [3:0] t1, t2, t3, t4;

   gate_target u_gate_target (
      .gate_select (gate_select),
      .o_1         (t1),
      .o_2         (t2),
      .o_3         (t3),
      .o_4         (t4)
   );

   // ------------------------------------------------------------------
   // Datapath registers
   // ------------------------------------------------------------------
   logic signed [3:0] w1_reg, w2_reg, b_reg;
   logic signed [3:0] target;
   logic signed [3:0] wt1_update, wt2_update, bias_update;
   logic signed [3:0] prev_wt1_update, prev_wt2_update, prev_bias_update;
   logic              epoch_changed;

   assign percep_w1        = w1_reg;
   assign percep_w2        = w2_reg;
   assign percep_bias      = b_reg;
   assign prev_percep_wt_1 = prev_wt1_update;
   assign prev_percep_wt_2 = prev_wt2_update;
   assign prev_percep_bias = prev_bias_update;

   // combinational helpers
   logic signed [3:0] y_in_calc;
   logic signed [3:0] neg_thr;
   logic signed [3:0] u1, u2, ub;
   logic              differs;

   always_comb begin
      y_in_calc = b_reg + (x1 * w1_reg) + (x2 * w2_reg);
      neg_thr   = -threshold;
      if ((y != target) && learning_rate) begin
         u1 = x1 * target;
         u2 = x2 * target;
         ub = target;
      end else begin
         u1 = 4'sd0;
         u2 = 4'sd0;
         ub = 4'sd0;
      end
      differs = (wt1_update  != prev_wt1_update) ||
                (wt2_update  != prev_wt2_update) ||
                (bias_update != prev_bias_update);
   end

   always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin
         present_addr     <= 4'd0;
         w1_reg           <= 4'sd0;
         w2_reg           <= 4'sd0;
         b_reg            <= 4'sd0;
         y_in             <= 4'sd0;
         y                <= 4'sd0;
         target           <= 4'sd0;
         wt1_update       <= 4'sd0;
         wt2_update       <= 4'sd0;
         bias_update      <= 4'sd0;
         prev_wt1_update  <= 4'sd0;
         prev_wt2_update  <= 4'sd0;
         prev_bias_update <= 4'sd0;
         input_index      <= 3'd0;
         stop             <= 1'b0;
         epoch_changed    <= 1'b0;
      end else if (!stop) begin
         present_addr <= next_addr;
         case (train_action)
            4'd0: begin // initialization
               w1_reg           <= 4'sd0;
               w2_reg           <= 4'sd0;
               b_reg            <= 4'sd0;
               y_in             <= 4'sd0;
               y                <= 4'sd0;
               target           <= 4'sd0;
               wt1_update       <= 4'sd0;
               wt2_update       <= 4'sd0;
               bias_update      <= 4'sd0;
               prev_wt1_update  <= 4'sd0;
               prev_wt2_update  <= 4'sd0;
               prev_bias_update <= 4'sd0;
               input_index      <= 3'd0;
               stop             <= 1'b0;
               epoch_changed    <= 1'b0;
            end
            4'd1: begin // compute y_in and y
               y_in <= y_in_calc;
               if (y_in_calc > threshold)
                  y <= 4'sd1;
               else if ((y_in_calc >= neg_thr) && (y_in_calc <= threshold))
                  y <= 4'sd0;
               else
                  y <= -4'sd1;
            end
            4'd2: begin // target selection
               case (input_index)
                  3'd0:    target <= t1;
                  3'd1:    target <= t2;
                  3'd2:    target <= t3;
                  default: target <= t4;
               endcase
            end
            4'd3: begin // weight / bias update
               wt1_update  <= u1;
               wt2_update  <= u2;
               bias_update <= ub;
               w1_reg      <= w1_reg + u1;
               w2_reg      <= w2_reg + u2;
               b_reg       <= b_reg  + ub;
            end
            4'd4: begin // convergence comparison
               if (differs)
                  epoch_changed <= 1'b1;
               prev_wt1_update  <= wt1_update;
               prev_wt2_update  <= wt2_update;
               prev_bias_update <= bias_update;
            end
            4'd5: begin // finalize / prepare next sample or epoch
               if (input_index >= 3'd3) begin
                  input_index <= 3'd0;
                  if (!epoch_changed)
                     stop <= 1'b1;
                  epoch_changed <= 1'b0;
               end else begin
                  input_index <= input_index + 3'd1;
               end
            end
            default: ;
         endcase
      end
   end

endmodule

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
         default: begin // NOR
            o_1 = 4'sd1;  o_2 = -4'sd1; o_3 = -4'sd1; o_4 = -4'sd1;
         end
      endcase
   end
endmodule
