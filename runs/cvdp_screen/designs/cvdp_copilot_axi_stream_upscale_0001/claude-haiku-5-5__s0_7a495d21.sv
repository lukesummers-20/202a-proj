module axis_upscale (
    input  logic        clk,
    input  logic        resetn,

    input  logic        dfmt_enable,
    input  logic        dfmt_type,
    input  logic        dfmt_se,

    input  logic        s_axis_valid,
    output logic        s_axis_ready,
    input  logic [23:0] s_axis_data,

    output logic        m_axis_valid,
    input  logic        m_axis_ready,
    output logic [31:0] m_axis_data
);

    // Data format processing (combinational)
    logic        msb_fwd;     // bit carried forward to output bit [23]
    logic [23:0] payload;     // 24-bit payload after format processing
    logic        ext_bit;     // bit replicated into output [31:24]
    logic [31:0] upscaled;

    always_comb begin
        if (dfmt_enable) begin
            msb_fwd = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
        end else begin
            msb_fwd = s_axis_data[23];
        end

        payload = s_axis_data;
        payload[23] = msb_fwd;

        if (dfmt_enable && dfmt_se)
            ext_bit = msb_fwd;
        else
            ext_bit = 1'b0;

        upscaled = {{8{ext_bit}}, payload};
    end

    // Single pipeline register stage
    logic        valid_r;
    logic [31:0] data_r;

    assign s_axis_ready = ~valid_r | m_axis_ready;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            valid_r <= 1'b0;
            data_r  <= 32'd0;
        end else if (s_axis_ready) begin
            valid_r <= s_axis_valid;
            if (s_axis_valid)
                data_r <= upscaled;
        end
    end

    assign m_axis_valid = valid_r;
    // Output held at zero while reset is asserted
    assign m_axis_data  = resetn ? data_r : 32'd0;

endmodule
