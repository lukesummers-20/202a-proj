// gcd_top.sv
// Top-level GCD design (Euclidean algorithm via repeated subtraction)
// Contains: gcd_top, gcd_controlpath, gcd_datapath

module gcd_top #(
  parameter int WIDTH = 4
) (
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

  gcd_controlpath #(
    .WIDTH(WIDTH)
  ) u_gcd_controlpath (
    .clk               (clk),
    .rst               (rst),
    .go                (go),
    .equal             (equal),
    .greater_than      (greater_than),
    .controlpath_state (controlpath_state),
    .done              (done)
  );

  gcd_datapath #(
    .WIDTH(WIDTH)
  ) u_gcd_datapath (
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
  parameter int WIDTH = 4
) (
  input  logic       clk,
  input  logic       rst,
  input  logic       go,
  input  logic       equal,
  input  logic       greater_than,
  output logic [1:0] controlpath_state,
  output logic       done
);

  localparam logic [1:0] S0 = 2'd0; // IDLE
  localparam logic [1:0] S1 = 2'd1; // DONE
  localparam logic [1:0] S2 = 2'd2; // A > B
  localparam logic [1:0] S3 = 2'd3; // B > A

  logic [1:0] curr_state, next_state;

  // State register
  always_ff @(posedge clk) begin
    if (rst)
      curr_state <= S0;
    else
      curr_state <= next_state;
  end

  // Next-state logic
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

  // Registered done output (one cycle pulse)
  always_ff @(posedge clk) begin
    if (rst)
      done <= 1'b0;
    else
      done <= (curr_state == S1);
  end

  assign controlpath_state = curr_state;

endmodule


module gcd_datapath #(
  parameter int WIDTH = 4
) (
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

  // Comparison logic
  always_comb begin
    if (controlpath_state == S0) begin
      equal        = (A == B);
      greater_than = (A > B);
    end else begin
      equal        = (A_ff == B_ff);
      greater_than = (A_ff > B_ff);
    end
  end

  // Data registers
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
          if (greater_than)
            A_ff <= A_ff - B_ff;
        end
        S3: begin
          if (!equal && !greater_than)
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
