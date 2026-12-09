module gcd_top #(
  parameter WIDTH = 4
)(
  input  logic             clk,
  input  logic             rst,
  input  logic [WIDTH-1:0] A,
  input  logic [WIDTH-1:0] B,
  input  logic             go,
  output logic [WIDTH-1:0] OUT,
  output logic             done
);

  logic       equal;
  logic       greater_than;
  logic [1:0] controlpath_state;

  gcd_controlpath #(.WIDTH(WIDTH)) u_ctrl (
    .clk               (clk),
    .rst               (rst),
    .go                (go),
    .equal             (equal),
    .greater_than      (greater_than),
    .controlpath_state (controlpath_state),
    .done              (done)
  );

  gcd_datapath #(.WIDTH(WIDTH)) u_dp (
    .clk               (clk),
    .rst               (rst),
    .A                 (A),
    .B                 (B),
    .controlpath_state (controlpath_state),
    .equal             (equal),
    .greater_than      (greater_than),
    .OUT               (OUT)
  );

endmodule


module gcd_controlpath #(
  parameter WIDTH = 4
)(
  input  logic       clk,
  input  logic       rst,
  input  logic       go,
  input  logic       equal,
  input  logic       greater_than,
  output logic [1:0] controlpath_state,
  output logic       done
);

  localparam logic [1:0] S0 = 2'd0;
  localparam logic [1:0] S1 = 2'd1;
  localparam logic [1:0] S2 = 2'd2;
  localparam logic [1:0] S3 = 2'd3;

  logic [1:0] curr_state, next_state;

  always_comb begin
    next_state = S0;
    case (curr_state)
      S0: begin
        if (go) begin
          if (equal)             next_state = S1;
          else if (greater_than) next_state = S2;
          else                   next_state = S3;
        end else begin
          next_state = S0;
        end
      end
      S1: next_state = S0;
      S2, S3: begin
        if (equal)             next_state = S1;
        else if (greater_than) next_state = S2;
        else                   next_state = S3;
      end
      default: next_state = S0;
    endcase
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      curr_state <= S0;
      done       <= 1'b0;
    end else begin
      curr_state <= next_state;
      done       <= (curr_state == S1);
    end
  end

  assign controlpath_state = curr_state;

endmodule


module gcd_datapath #(
  parameter WIDTH = 4
)(
  input  logic             clk,
  input  logic             rst,
  input  logic [WIDTH-1:0] A,
  input  logic [WIDTH-1:0] B,
  input  logic [1:0]       controlpath_state,
  output logic             equal,
  output logic             greater_than,
  output logic [WIDTH-1:0] OUT
);

  localparam logic [1:0] S0 = 2'd0;
  localparam logic [1:0] S1 = 2'd1;
  localparam logic [1:0] S2 = 2'd2;
  localparam logic [1:0] S3 = 2'd3;

  logic [WIDTH-1:0] A_ff, B_ff;

  always_comb begin
    if (controlpath_state == S0) begin
      equal        = (A == B);
      greater_than = (A > B);
    end else begin
      equal        = (A_ff == B_ff);
      greater_than = (A_ff > B_ff);
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      A_ff <= '0;
      B_ff <= '0;
      OUT  <= '0;
    end else begin
      case (controlpath_state)
        S0: begin
          A_ff <= A;
          B_ff <= B;
        end
        S1: begin
          OUT <= A_ff;
        end
        S2: begin
          if (A_ff > B_ff)
            A_ff <= A_ff - B_ff;
        end
        S3: begin
          if (B_ff > A_ff)
            B_ff <= B_ff - A_ff;
        end
        default: begin
          A_ff <= A_ff;
          B_ff <= B_ff;
        end
      endcase
    end
  end

endmodule
