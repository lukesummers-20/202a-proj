// ============================================================================
// GCD computation using the Euclidean (subtractive) algorithm
// File: rtl/gcd_top.sv
// Contains: gcd_top, gcd_controlpath, gcd_datapath
// ============================================================================

// ----------------------------------------------------------------------------
// Top level: integrates control path and datapath
// ----------------------------------------------------------------------------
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
//   S0 (2'b00) : IDLE   - wait for go
//   S1 (2'b01) : DONE   - A == B, result is latched into OUT; done asserted
//   S2 (2'b10) : A > B  - datapath subtracts B from A
//   S3 (2'b11) : B > A  - datapath subtracts A from B
// ----------------------------------------------------------------------------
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

    logic [1:0] next_state;

    // Next-state logic
    always_comb begin
        case (controlpath_state)
            S0: begin
                if (go)
                    next_state = equal ? S1 : (greater_than ? S2 : S3);
                else
                    next_state = S0;
            end
            S1: next_state = S0;
            S2,
            S3: next_state = equal ? S1 : (greater_than ? S2 : S3);
            default: next_state = S0;
        endcase
    end

    // State and registered done output
    always_ff @(posedge clk) begin
        if (rst) begin
            controlpath_state <= S0;
            done              <= 1'b0;
        end else begin
            controlpath_state <= next_state;
            done              <= (controlpath_state == S1);
        end
    end

endmodule


// ----------------------------------------------------------------------------
// Datapath: holds working registers A_ff / B_ff, performs subtraction,
// generates comparison flags, and latches the final result into OUT.
// ----------------------------------------------------------------------------
module gcd_datapath #(
    parameter int WIDTH = 4
) (
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] A,
    input  logic [WIDTH-1:0] B,
    input  logic [1:0]       controlpath_state,
    output logic [WIDTH-1:0] OUT,
    output logic             equal,
    output logic             greater_than
);

    localparam logic [1:0] S0 = 2'd0;
    localparam logic [1:0] S1 = 2'd1;
    localparam logic [1:0] S2 = 2'd2;
    localparam logic [1:0] S3 = 2'd3;

    logic [WIDTH-1:0] A_ff;
    logic [WIDTH-1:0] B_ff;

    logic [WIDTH-1:0] cmp_a;
    logic [WIDTH-1:0] cmp_b;

    // Comparison operands: external inputs in S0, internal registers otherwise
    always_comb begin
        if (controlpath_state == S0) begin
            cmp_a = A;
            cmp_b = B;
        end else begin
            cmp_a = A_ff;
            cmp_b = B_ff;
        end
    end

    assign equal        = (cmp_a == cmp_b);
    assign greater_than = (cmp_a >  cmp_b);

    // Sequential datapath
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
                    OUT <= A_ff; // A_ff == B_ff here
                end
                S2: begin
                    if (greater_than)
                        A_ff <= A_ff - B_ff;
                end
                S3: begin
                    if (!greater_than && !equal)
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
