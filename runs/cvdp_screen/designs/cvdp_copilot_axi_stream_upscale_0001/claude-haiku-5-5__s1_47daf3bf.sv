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

    logic [31:0] upscaled;

    // Format-dependent upscaling
    always_comb begin
        if (!dfmt_enable) begin
            // Zero-extend the 24-bit input into 32 bits
            upscaled = {8'b0, s_axis_data};
        end else begin
            // Bits [22:0] pass through unchanged
            upscaled[22:0] = s_axis_data[22:0];
            // Bit 23 carries the MSB, optionally inverted
            upscaled[23]   = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
            // Bits [31:24] are sign-extended from the 23rd bit or zero-filled
            upscaled[31:24] = dfmt_se ? {8{s_axis_data[23]}} : 8'b0;
        end
    end

    // Single pipeline register stage with valid/ready handshake
    assign s_axis_ready = ~m_axis_valid | m_axis_ready;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            m_axis_valid <= 1'b0;
            m_axis_data  <= 32'b0;
        end else if (s_axis_ready) begin
            m_axis_valid <= s_axis_valid;
            if (s_axis_valid) begin
                m_axis_data <= upscaled;
            end
        end
    end

endmodule
