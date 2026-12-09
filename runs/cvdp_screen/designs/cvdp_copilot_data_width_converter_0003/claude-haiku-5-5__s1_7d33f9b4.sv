// ============================================================================
// Module: data_width_converter
// Description: Aggregates four consecutive valid 32-bit input samples into a
//              single 128-bit output word. The first accepted sample occupies
//              the most significant 32 bits ([127:96]) and the fourth sample
//              occupies the least significant 32 bits ([31:0]).
//
//              - Asynchronous active-high reset clears all internal state.
//              - A gap (data_valid low) before four samples are collected
//                discards the partial sequence, so only four *consecutive*
//                valid inputs produce an output.
//              - o_data_out_valid is asserted for one clock cycle after the
//                fourth valid input is captured. The sequence counter is
//                cleared automatically, preparing for the next group.
// ============================================================================
module data_width_converter (
    input  wire         clk,
    input  wire         reset,          // asynchronous, active-high
    input  wire [31:0]  data_in,
    input  wire         data_valid,
    output reg  [127:0] o_data_out,
    output reg          o_data_out_valid
);

    // Internal state
    reg [95:0] shift_buf;   // holds the first three accepted samples
    reg [1:0]  count;       // number of valid samples currently collected (0..3)

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            shift_buf        <= 96'd0;
            count            <= 2'd0;
            o_data_out       <= 128'd0;
            o_data_out_valid <= 1'b0;
        end
        else begin
            // Default: output valid is a single-cycle pulse
            o_data_out_valid <= 1'b0;

            if (data_valid) begin
                if (count == 2'd3) begin
                    // Fourth consecutive valid sample: assemble full word
                    o_data_out       <= {shift_buf, data_in};
                    o_data_out_valid <= 1'b1;
                    count            <= 2'd0;
                    shift_buf        <= 96'd0;
                end
                else begin
                    // Shift in the new sample (oldest ends up in MSBs)
                    shift_buf <= {shift_buf[63:0], data_in};
                    count     <= count + 2'd1;
                end
            end
            else begin
                // Gap in valid data: discard partial sequence and restart
                if (count != 2'd0) begin
                    count     <= 2'd0;
                    shift_buf <= 96'd0;
                end
            end
        end
    end

endmodule
