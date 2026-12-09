// File: rtl/gcd_top.sv
// Contains: gcd_top, gcd_controlpath, gcd_datapath

// ============================================================================
// GCD Control Path
// ============================================================================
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

    // FSM state encoding
    localparam logic [1:0] S0_IDLE = 2'b00; // Wait for go
    localparam logic [1:0] S1_DONE = 2'b01; // Result available, done asserted
    localparam logic [1:0] S2_AGTB = 2'b10; // A > B : subtract B from A
    localparam logic [1:0] S3_BGTA = 2'b11; // B > A : subtract A from B

    logic [1:0] state_reg;
    logic [1:0] state_next;

    // State register (synchronous reset)
    always_ff @(posedge clk) begin
        if (rst)
            state_reg <= S0_IDLE;
        else
            state_reg <= state_next;
    end

    // Next-state logic
    always_comb begin
        case (state_reg)
            S0_IDLE: begin
                // Start computation on go; the datapath latches A/B on this edge
                if (go)
                    state_next = S2_AGTB;
                else
                    state_next = S0_IDLE;
            end

            S1_DONE: begin
                // Output has been provided, return to idle
                state_next = S0_IDLE;
            end

            S2_AGTB,
            S3_BGTA: begin
                if (equal)
                    state_next = S1_DONE;
                else if (greater_than)
                    state_next = S2_AGTB;
                else
                    state_next = S3_BGTA;
            end

            default: begin
                state_next = S0_IDLE;
            end
        endcase
    end

    // Outputs
    assign controlpath_state = state_reg;
    assign done              = (state_reg == S1_DONE);

endmodule

// ============================================================================
// GCD Datapath
// ============================================================================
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

    // FSM state encoding (must match gcd_controlpath)
    localparam logic [1:0] S0_IDLE = 2'b00;
    localparam logic [1:0] S1_DONE = 2'b01;
    localparam logic [1:0] S2_AGTB = 2'b10;
    localparam logic [1:0] S3_BGTA = 2'b11;

    logic [WIDTH-1:0] A_ff;
    logic [WIDTH-1:0] B_ff;

    logic [WIDTH-1:0] cmp_a;
    logic [WIDTH-1:0] cmp_b;

    // Comparison source: inputs in S0, internal registers otherwise
    always_comb begin
        if (controlpath_state == S0_IDLE) begin
            cmp_a = A;
            cmp_b = B;
        end else begin
            cmp_a = A_ff;
            cmp_b = B_ff;
        end
    end

    assign equal        = (cmp_a == cmp_b);
    assign greater_than = (cmp_a >  cmp_b);

    // Operand registers
    always_ff @(posedge clk) begin
        if (rst) begin
            A_ff <= '0;
            B_ff <= '0;
        end else begin
            case (controlpath_state)
                S0_IDLE: begin
                    A_ff <= A;
                    B_ff <= B;
                end
                S2_AGTB: begin
                    if (A_ff > B_ff)
                        A_ff <= A_ff - B_ff;
                end
                S3_BGTA: begin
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

    // Result register: loaded at the edge where A_ff == B_ff is detected
    always_ff @(posedge clk) begin
        if (rst)
            OUT <= '0;
        else if ((controlpath_state == S2_AGTB || controlpath_state == S3_BGTA) && equal)
            OUT <= A_ff;
    end

endmodule

// ============================================================================
// GCD Top
// ============================================================================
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
    ) u_datapath (
        .clk               (clk),
        .rst               (rst),
        .A                 (A),
        .B                 (B),
        .controlpath_state (controlpath_state),
        .OUT               (OUT),
        .equal             (equal),
        .greater_than      (greater_than)
    );

endmodule
