// File: rtl/gcd_top.sv
// Contains: gcd_top (top level), gcd_controlpath (FSM), gcd_datapath (arithmetic)

module gcd_top #(
    parameter WIDTH = 4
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
        .clk            (clk),
        .rst            (rst),
        .go             (go),
        .equal          (equal),
        .greater_than   (greater_than),
        .controlpath_state(controlpath_state),
        .done           (done)
    );

    gcd_datapath #(
        .WIDTH(WIDTH)
    ) u_datapath (
        .clk            (clk),
        .rst            (rst),
        .A              (A),
        .B              (B),
        .controlpath_state(controlpath_state),
        .OUT            (OUT),
        .equal          (equal),
        .greater_than   (greater_than)
    );

endmodule


module gcd_controlpath #(
    parameter WIDTH = 4
) (
    input  logic       clk,
    input  logic       rst,
    input  logic       go,
    input  logic       equal,
    input  logic       greater_than,
    output logic [1:0] controlpath_state,
    output logic       done
);

    localparam logic [1:0] S0_IDLE = 2'b00;
    localparam logic [1:0] S1_DONE = 2'b01;
    localparam logic [1:0] S2_AGTB = 2'b10;
    localparam logic [1:0] S3_BGTA = 2'b11;

    logic [1:0] next_state;

    always_comb begin
        case (controlpath_state)
            S0_IDLE: begin
                if (go) begin
                    if (equal)              next_state = S1_DONE;
                    else if (greater_than)  next_state = S2_AGTB;
                    else                    next_state = S3_BGTA;
                end else begin
                    next_state = S0_IDLE;
                end
            end
            S1_DONE: next_state = S0_IDLE;
            S2_AGTB,
            S3_BGTA: begin
                if (equal)              next_state = S1_DONE;
                else if (greater_than)  next_state = S2_AGTB;
                else                    next_state = S3_BGTA;
            end
            default: next_state = S0_IDLE;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            controlpath_state <= S0_IDLE;
            done              <= 1'b0;
        end else begin
            controlpath_state <= next_state;
            done              <= (next_state == S1_DONE);
        end
    end

endmodule


module gcd_datapath #(
    parameter WIDTH = 4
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

    localparam logic [1:0] S0_IDLE = 2'b00;
    localparam logic [1:0] S1_DONE = 2'b01;
    localparam logic [1:0] S2_AGTB = 2'b10;
    localparam logic [1:0] S3_BGTA = 2'b11;

    logic [WIDTH-1:0] A_ff;
    logic [WIDTH-1:0] B_ff;

    // Comparison source: external inputs in S0, internal registers otherwise
    logic [WIDTH-1:0] cmp_a;
    logic [WIDTH-1:0] cmp_b;

    always_comb begin
        cmp_a        = (controlpath_state == S0_IDLE) ? A : A_ff;
        cmp_b        = (controlpath_state == S0_IDLE) ? B : B_ff;
        equal        = (cmp_a == cmp_b);
        greater_than = (cmp_a >  cmp_b);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            A_ff <= '0;
            B_ff <= '0;
            OUT  <= '0;
        end else begin
            // Latch inputs while idle
            if (controlpath_state == S0_IDLE) begin
                A_ff <= A;
                B_ff <= B;
            end
            // Subtract smaller from larger until equal
            else if (controlpath_state == S2_AGTB || controlpath_state == S3_BGTA) begin
                if (!equal) begin
                    if (greater_than)
                        A_ff <= A_ff - B_ff;
                    else
                        B_ff <= B_ff - A_ff;
                end
            end

            // Capture the GCD on the edge where computation completes
            if (equal && (controlpath_state != S1_DONE)) begin
                OUT <= (controlpath_state == S0_IDLE) ? A : A_ff;
            end
        end
    end

endmodule
