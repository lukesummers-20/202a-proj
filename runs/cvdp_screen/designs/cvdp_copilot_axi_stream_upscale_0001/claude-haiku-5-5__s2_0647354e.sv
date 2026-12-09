module axis_upscale (
    input  logic        clk,
    input  logic        resetn,

    input  logic        dfmt_enable,
    input  logic        dfmt_type,
    input  logic        dfmt_se,

    input  logic        s_axis_valid,
    input  logic [23:0] s_axis_data,
    output logic        s_axis_ready,

    output logic        m_axis_valid,
    output logic [31:0] m_axis_data,
    input  logic        m_axis_ready
);

    logic [31:0] upscaled_data;

    // Data format logic
    always_comb begin
        if (!dfmt_enable) begin
            // Zero extension: 8 zeros concatenated with the 24-bit input
            upscaled_data = {8'b0, s_axis_data};
        end else begin
            // Bits [22:0] pass through unchanged
            upscaled_data[22:0] = s_axis_data[22:0];
            // Bit 23 carries forward the MSB, optionally inverted
            upscaled_data[23]   = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
            // Bits [31:24] are sign extension (MSB of input) or zeros
            upscaled_data[31:24] = dfmt_se ? {8{s_axis_data[23]}} : 8'b0;
        end
    end

    // Single pipeline register stage with ready/valid handshake
    assign s_axis_ready = m_axis_ready | ~m_axis_valid;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            m_axis_valid <= 1'b0;
            m_axis_data  <= 32'b0;
        end else begin
            if (s_axis_ready) begin
                m_axis_valid <= s_axis_valid;
                if (s_axis_valid) begin
                    m_axis_data <= upscaled_data;
                end
            end
        end
    end

endmodule
