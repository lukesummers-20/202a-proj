// ============================================================================
// GCD computation using the Euclidean (subtractive) algorithm
// Modules: gcd_top, gcd_controlpath, gcd_datapath
// ============================================================================

// ----------------------------------------------------------------------------
// Top level: integrates control path and datapath
// ----------------------------------------------------------------------------
module gcd_top #(
    parameter int WIDTH = 4
)(
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] A,
    input  logic [WIDTH-1:0] B,
    input  logic             go,
    output logic [WIDTH-1:0] OUT,
    output logic             done
);

    logic [1:0] controlpath_state;
    logic       equal;
    logic       greater_than;

    gcd_controlpath #(
        .WIDTH(WIDTH)
    ) u_controlpath (
        .clk              (clk),
        .rst              (rst),
        .go               (go),
        .equal            (equal),
        .greater_than     (greater_than),
        .controlpath_state(controlpath_state),
        .done             (done)
    );

    gcd_datapath #(
        .WIDTH(WIDTH)
    ) u_datapath (
        .clk              (clk),
        .rst              (rst),
        .A                (A),
        .B                (B),
        .controlpath_state(controlpath_state),
        .OUT              (OUT),
        .equal            (equal),
        .greater_than     (greater_than)
    );

endmodule

// ----------------------------------------------------------------------------
// Control path: FSM controlling the GCD computation
//   S0 (2'b00) : IDLE  - wait for go
//   S1 (2'b01) : DONE  - done asserted, result available
//   S2 (2'b10) : A > B - subtract B from A
//   S3 (2'b11) : B > A - subtract A from B
// ----------------------------------------------------------------------------
module gcd_controlpath #(
    parameter int WIDTH = 4
)(
    input  logic       clk,
    input  logic       rst,
    input  logic       go,
    input  logic       equal,
    input  logic       greater_than,
    output logic [1:0] controlpath_state,
    output logic       done
);

    localparam logic [1:0] S0 = 2'b00;  // IDLE
    localparam logic [1:0] S1 = 2'b01;  // DONE
    localparam logic [1:0] S2 = 2'b10;  // A > B
    localparam logic [1:0] S3 = 2'b11;  // B > A

    logic [1:0] next_state;

    always_comb begin
        case (controlpath_state)
            S0: begin
                if (go) begin
                    if (equal)              next_state = S1;
                    else if (greater_than)  next_state = S2;
                    else                    next_state = S3;
                end else begin
                    next_state = S0;
                end
            end
            S1: next_state = S0;
            S2,
            S3: begin
                if (equal)              next_state = S1;
                else if (greater_than)  next_state = S2;
                else                    next_state = S3;
            end
            default: next_state = S0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            controlpath_state <= S0;
            done              <= 1'b0;
        end else begin
            controlpath_state <= next_state;
            done              <= (next_state == S1);
        end
    end

endmodule

// ----------------------------------------------------------------------------
// Datapath: holds working values A_ff / B_ff, performs subtraction and
// comparison, and produces the GCD result on OUT.
// ----------------------------------------------------------------------------
module gcd_datapath #(
    parameter int WIDTH = 4
)(
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] A,
    input  logic [WIDTH-1:0] B,
    input  logic [1:0]       controlpath_state,
    output logic [WIDTH-1:0] OUT,
    output logic             equal,
    output logic             greater_than
);

    localparam logic [1:0] S0 = 2'b00;  // IDLE
    localparam logic [1:0] S1 = 2'b01;  // DONE
    localparam logic [1:0] S2 = 2'b10;  // A > B
    localparam logic [1:0] S3 = 2'b11;  // B > A

    logic [WIDTH-1:0] A_ff;
    logic [WIDTH-1:0] B_ff;

    // Comparison source: external inputs in S0, internal registers otherwise
    logic [WIDTH-1:0] cmp_A;
    logic [WIDTH-1:0] cmp_B;

    assign cmp_A = (controlpath_state == S0) ? A : A_ff;
    assign cmp_B = (controlpath_state == S0) ? B : B_ff;

    assign equal        = (cmp_A == cmp_B);
    assign greater_than = (cmp_A >  cmp_B);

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
                S2: begin
                    if (!equal && greater_than)
                        A_ff <= A_ff - B_ff;
                end
                S3: begin
                    if (!equal && !greater_than)
                        B_ff <= B_ff - A_ff;
                end
                default: begin
                    // S1: hold values
                end
            endcase

            if (equal)
                OUT <= cmp_A;
        end
    end

endmodule
