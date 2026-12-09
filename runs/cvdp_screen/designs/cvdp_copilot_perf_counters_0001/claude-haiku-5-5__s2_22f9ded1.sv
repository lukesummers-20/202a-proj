// File: rtl/cvdp_copilot_perf_counters.sv
// Description: Parameterizable performance counter with software-controlled read/clear.
//   - cpu_trig_i increments the internal counter (count_q).
//   - p_count_o presents count_q only while sw_req_i is asserted; otherwise it is zero.
//   - When a software read occurs (sw_req_i high), count_q is cleared at the next
//     clock edge. A trigger coinciding with the read is not lost: it is counted
//     into the freshly cleared value, so the read and counting remain independent.
//   - Counter wraps naturally on overflow at CNT_W bits.
//   - Positive-edge flip-flops with asynchronous active-high reset.

module cvdp_copilot_perf_counters #(
    parameter int CNT_W = 32  // Counter width (must be >= 1)
) (
    input  logic             clk,        // Clock (positive edge triggered)
    input  logic             reset,      // Asynchronous active-high reset
    input  logic             sw_req_i,   // Software read request
    input  logic             cpu_trig_i, // CPU pipeline trigger event
    output logic [CNT_W-1:0] p_count_o   // Performance counter output
);

    // Internal counter register
    logic [CNT_W-1:0] count_q;
    logic [CNT_W-1:0] count_d;

    // Next-state logic:
    //   - On a software read, the counter is cleared (takes effect at next edge).
    //   - A trigger in the same cycle is accumulated onto the (possibly cleared) value.
    //   - Addition wraps on overflow at CNT_W bits.
    always_comb begin
        if (sw_req_i) begin
            count_d = {CNT_W{1'b0}} + {{(CNT_W-1){1'b0}}, cpu_trig_i};
        end else begin
            count_d = count_q + {{(CNT_W-1){1'b0}}, cpu_trig_i};
        end
    end

    // Sequential logic: positive-edge flip-flops with asynchronous reset
    always_ff @(posedge clk or posedge reset) begin
        if (reset) begin
            count_q <= {CNT_W{1'b0}};
        end else begin
            count_q <= count_d;
        end
    end

    // Output: value is visible only during a software read; zero otherwise
    assign p_count_o = sw_req_i ? count_q : {CNT_W{1'b0}};

endmodule
