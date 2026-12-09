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

   // ------------------------------------------------------------
   // Gate target generation
   // ------------------------------------------------------------
   logic signed [3:0] t1, t2, t3, t4;

   gate_target u_gate_target (
      .gate_select (gate_select),
      .o_1         (t1),
      .o_2         (t2),
      .o_3         (t3),
      .o_4         (t4)
   );

   // ------------------------------------------------------------
   // Microcode ROM : [7:4] next address, [3:0] train action
   // ------------------------------------------------------------
   logic [7:0] microcode_rom [0:5];
   logic [7:0] microinstruction;
   logic [3:0] next_addr;
   logic [3:0] train_action;

   always_comb begin
      microcode_rom[0] = {4'd1, 4'd0}; // init
      microcode_rom[1] = {4'd2, 4'd1}; // compute y_in / y
      microcode_rom[2] = {4'd3, 4'd2}; // select target
      microcode_rom[3] = {4'd4, 4'd3}; // update weights / bias
      microcode_rom[4] = {4'd5, 4'd4}; // convergence check
      microcode_rom[5] = {4'd1, 4'd5}; // finalize / next sample
   end

   always_comb begin
      if (present_addr <= 4'd5)
         microinstruction = microcode_rom[present_addr];
      else
         microinstruction = microcode_rom[0];
      next_addr    = microinstruction[7:4];
      train_action = microinstruction[3:0];
   end

   // ------------------------------------------------------------
   // Internal registers
   // ------------------------------------------------------------
   logic signed [3:0] target;
   logic signed [3:0] wt1_update, wt2_update, bias_update;
   logic signed [3:0] prev_wt1_update, prev_wt2_update, prev_bias_update;

   assign prev_percep_wt_1 = prev_wt1_update;
   assign prev_percep_wt_2 = prev_wt2_update;
   assign prev_percep_bias = prev_bias_update;

   // Combinational helpers
   logic signed [3:0] y_in_calc;
   logic signed [3:0] y_calc;
   logic signed [3:0] sel_target;
   logic signed [3:0] wt1_upd_calc, wt2_upd_calc, bias_upd_calc;

   always_comb begin
      y_in_calc = percep_bias + (x1 * percep_w1) + (x2 * percep_w2);
      if (y_in_calc > threshold)
         y_calc = 4'sd1;
      else if (y_in_calc >= -threshold)
         y_calc = 4'sd0;
      else
         y_calc = -4'sd1;
   end

   always_comb begin
      case (input_index)
         3'd0:    sel_target = t1;
         3'd1:    sel_target = t2;
         3'd2:    sel_target = t3;
         3'd3:    sel_target = t4;
         default: sel_target = 4'sd0;
      endcase
   end

   always_comb begin
      if ((y != target) && learning_rate) begin
         wt1_upd_calc  = x1 * target;
         wt2_upd_calc  = x2 * target;
         bias_upd_calc = target;
      end else begin
         wt1_upd_calc  = 4'sd0;
         wt2_upd_calc  = 4'sd0;
         bias_upd_calc = 4'sd0;
      end
   end

   // ------------------------------------------------------------
   // Sequencer and datapath
   // ------------------------------------------------------------
   always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin
         present_addr     <= 4'd0;
         percep_w1        <= 4'sd0;
         percep_w2        <= 4'sd0;
         percep_bias      <= 4'sd0;
         stop             <= 1'b0;
         input_index      <= 3'd0;
         y_in             <= 4'sd0;
         y                <= 4'sd0;
         target           <= 4'sd0;
         wt1_update       <= 4'sd0;
         wt2_update       <= 4'sd0;
         bias_update      <= 4'sd0;
         prev_wt1_update  <= 4'sd0;
         prev_wt2_update  <= 4'sd0;
         prev_bias_update <= 4'sd0;
      end else begin
         present_addr <= next_addr;
         case (train_action)
            4'd0: begin
               percep_w1        <= 4'sd0;
               percep_w2        <= 4'sd0;
               percep_bias      <= 4'sd0;
               stop             <= 1'b0;
               input_index      <= 3'd0;
               y_in             <= 4'sd0;
               y                <= 4'sd0;
               target           <= 4'sd0;
               wt1_update       <= 4'sd0;
               wt2_update       <= 4'sd0;
               bias_update      <= 4'sd0;
               prev_wt1_update  <= 4'sd0;
               prev_wt2_update  <= 4'sd0;
               prev_bias_update <= 4'sd0;
            end
            4'd1: begin
               y_in <= y_in_calc;
               y    <= y_calc;
            end
            4'd2: begin
               target <= sel_target;
            end
            4'd3: begin
               wt1_update  <= wt1_upd_calc;
               wt2_update  <= wt2_upd_calc;
               bias_update <= bias_upd_calc;
               percep_w1   <= percep_w1   + wt1_upd_calc;
               percep_w2   <= percep_w2   + wt2_upd_calc;
               percep_bias <= percep_bias + bias_upd_calc;
            end
            4'd4: begin
               if ((wt1_update  == prev_wt1_update) &&
                   (wt2_update  == prev_wt2_update) &&
                   (bias_update == prev_bias_update)) begin
                  stop <= 1'b1;
               end else begin
                  prev_wt1_update  <= wt1_update;
                  prev_wt2_update  <= wt2_update;
                  prev_bias_update <= bias_update;
               end
            end
            4'd5: begin
               if (input_index >= 3'd3)
                  input_index <= 3'd0;
               else
                  input_index <= input_index + 3'd1;
            end
            default: ;
         endcase
      end
   end

endmodule

// ------------------------------------------------------------
// Gate target submodule
// ------------------------------------------------------------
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
            o_1 = 4'sd0;  o_2 = 4'sd0;  o_3 = 4'sd0;  o_4 = 4'sd0;
         end
      endcase
   end
endmodule
