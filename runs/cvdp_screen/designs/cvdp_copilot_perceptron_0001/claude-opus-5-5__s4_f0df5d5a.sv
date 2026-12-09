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
   // Target generation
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
   // Microcode ROM : [15:12] next address, [11:8] train action
   // ------------------------------------------------------------------
   logic [15:0] microcode_rom [0:5];
   logic [15:0] microinstruction;
   logic [3:0]  next_addr;
   logic [3:0]  train_action;

   always_comb begin
      microcode_rom[0] = 16'b0001_0000_0000_0000; // init         -> 1
      microcode_rom[1] = 16'b0010_0001_0000_0000; // compute y    -> 2
      microcode_rom[2] = 16'b0011_0010_0000_0000; // select target-> 3
      microcode_rom[3] = 16'b0100_0011_0000_0000; // update       -> 4
      microcode_rom[4] = 16'b0101_0100_0000_0000; // check conv   -> 5
      microcode_rom[5] = 16'b0001_0101_0000_0000; // finalize     -> 1
   end

   always_comb begin
      if (present_addr <= 4'd5)
         microinstruction = microcode_rom[present_addr];
      else
         microinstruction = 16'b0000_0000_0000_0000;
      next_addr    = microinstruction[15:12];
      train_action = microinstruction[11:8];
   end

   always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n)
         present_addr <= 4'd0;
      else
         present_addr <= next_addr;
   end

   // ------------------------------------------------------------------
   // Datapath
   // ------------------------------------------------------------------
   logic signed [3:0] target;
   logic signed [3:0] wt1_update, wt2_update, bias_update;
   logic signed [3:0] wt1_upd_c, wt2_upd_c, bias_upd_c;
   logic signed [3:0] y_in_c;
   logic signed [3:0] neg_thr;
   logic signed [3:0] sel_target;

   assign neg_thr = -threshold;

   always_comb begin
      y_in_c = percep_bias + (x1 * percep_w1) + (x2 * percep_w2);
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
         wt1_upd_c  = x1 * target;
         wt2_upd_c  = x2 * target;
         bias_upd_c = target;
      end else begin
         wt1_upd_c  = 4'sd0;
         wt2_upd_c  = 4'sd0;
         bias_upd_c = 4'sd0;
      end
   end

   always_ff @(posedge clk or negedge rst_n) begin
      if (!rst_n) begin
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
         prev_percep_wt_1 <= 4'sd0;
         prev_percep_wt_2 <= 4'sd0;
         prev_percep_bias <= 4'sd0;
      end else begin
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
               prev_percep_wt_1 <= 4'sd0;
               prev_percep_wt_2 <= 4'sd0;
               prev_percep_bias <= 4'sd0;
            end
            4'd1: begin
               y_in <= y_in_c;
               if (y_in_c > threshold)
                  y <= 4'sd1;
               else if ((y_in_c >= neg_thr) && (y_in_c <= threshold))
                  y <= 4'sd0;
               else
                  y <= -4'sd1;
            end
            4'd2: begin
               target <= sel_target;
            end
            4'd3: begin
               wt1_update  <= wt1_upd_c;
               wt2_update  <= wt2_upd_c;
               bias_update <= bias_upd_c;
               percep_w1   <= percep_w1   + wt1_upd_c;
               percep_w2   <= percep_w2   + wt2_upd_c;
               percep_bias <= percep_bias + bias_upd_c;
            end
            4'd4: begin
               if ((wt1_update == prev_percep_wt_1) &&
                   (wt2_update == prev_percep_wt_2) &&
                   (bias_update == prev_percep_bias))
                  stop <= 1'b1;
               else
                  stop <= 1'b0;
            end
            4'd5: begin
               prev_percep_wt_1 <= wt1_update;
               prev_percep_wt_2 <= wt2_update;
               prev_percep_bias <= bias_update;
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
