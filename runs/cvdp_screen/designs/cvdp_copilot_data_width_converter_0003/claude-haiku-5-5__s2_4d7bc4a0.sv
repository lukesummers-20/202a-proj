module data_width_converter (
    input  wire         clk,
    input  wire         reset,            // asynchronous, active-high
    input  wire [31:0]  data_in,
    input  wire         data_valid,
    output reg  [127:0] o_data_out,
    output reg          o_data_out_valid
);

    // Number of valid 32-bit samples captured so far (0..3)
    reg [1:0]  count;
    // Holds the first three samples of the current group
    reg [95:0] shift_buf;

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            count             <= 2'd0;
            shift_buf         <= 96'd0;
            o_data_out        <= 128'd0;
            o_data_out_valid  <= 1'b0;
        end else begin
            // Output valid is a one-cycle pulse
            o_data_out_valid <= 1'b0;

            if (data_valid) begin
                if (count == 2'd3) begin
                    // Fourth consecutive valid sample: emit the 128-bit word
                    // First received sample occupies the MSBs [127:96]
                    o_data_out       <= {shift_buf, data_in};
                    o_data_out_valid <= 1'b1;
                    count            <= 2'd0;
                end else begin
                    shift_buf <= {shift_buf[63:0], data_in};
                    count     <= count + 2'd1;
                end
            end else begin
                // A gap in valid data breaks the consecutive sequence;
                // discard the incomplete group and wait for new inputs
                count <= 2'd0;
            end
        end
    end

endmodule
