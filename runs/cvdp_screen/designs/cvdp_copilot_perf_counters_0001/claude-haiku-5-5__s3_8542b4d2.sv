// ============================================================================
// Module: cvdp_copilot_perf_counters
// Description: Parameterizable performance counter.
//   - Increments on each cycle where cpu_trig_i is high.
//   - Value is visible on p_count_o only while sw_req_i is high (combinational
//     read gate); otherwise p_count_o is zero.
//   - When a software read occurs (sw_req_i high on a rising clock edge), the
//     counter is cleared on that edge, so the next cycle starts from zero.
//     A trigger in the same cycle as the read is counted as the first event
//     after the clear, so it is not lost.
//   - Counter wraps on overflow (modulo 2^CNT_W).
//   - All state uses positive-edge flip-flops with an active-high asynchronous
//     reset.
// ============================================================================
module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 32  // Counter width (must be >= 1)
) (
    input  logic             clk,        // Clock (positive edge triggered)
    input  logic             reset,      // Active-high asynchronous reset
    input  logic             sw_req_i,   // Software read request
    input  logic             cpu_trig_i, // CPU pipeline event trigger
    output logic [CNT_W-1:0] p_count_o   // Performance counter output
);

    // Internal counter register
    logic [CNT_W-1:0] count_q;
    logic [CNT_W-1:0] count_d;

    // ------------------------------------------------------------------------
    // Next-state logic
    //   - sw_req_i : clear the counter (read-and-reset). If a trigger occurs in
    //                the same cycle, it counts as the first event after clear.
    //   - cpu_trig_i only : increment (wraps on overflow).
    //   - otherwise : hold.
    // ------------------------------------------------------------------------
    always_comb begin
        if (sw_req_i) begin
            count_d = cpu_trig_i ? {{(CNT_W-1){1'b0}}, 1'b1} : '0;
        end else if (cpu_trig_i) begin
            count_d = count_q + {{(CNT_W-1){1'b0}}, 1'b1};
        end else begin
            count_d = count_q;
        end
    end

    // ------------------------------------------------------------------------
    // State register: positive-edge flip-flop with asynchronous active-high reset
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            count_q <= '0;
        end else begin
            count_q <= count_d;
        end
    end

    // ------------------------------------------------------------------------
    // Output gating: value is visible only during a software read request.
    // Otherwise the output is zero.
    // ------------------------------------------------------------------------
    assign p_count_o = sw_req_i ? count_q : '0;

endmodule
