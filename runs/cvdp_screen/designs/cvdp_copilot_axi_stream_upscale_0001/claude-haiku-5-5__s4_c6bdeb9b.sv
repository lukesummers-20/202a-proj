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

    // Upscale 24-bit input to 32-bit output.
    // Bits [23:0] carry the input payload; bit 23 is optionally inverted (dfmt_type).
    // Bits [31:24] are filled with the sign extension of the input bit 23 (dfmt_se)
    // or with zeros.
    logic [31:0] upscaled;
    logic        msb_fwd;
    logic [7:0]  ext_bits;

    always_comb begin
        // Bit 23 carry-forward: inverted MSB when enabled with dfmt_type, else MSB
        msb_fwd  = (dfmt_enable && dfmt_type) ? ~s_axis_data[23] : s_axis_data[23];

        // Upper extension bits: sign-extend original bit 23 when enabled with dfmt_se, else zero
        ext_bits = (dfmt_enable && dfmt_se) ? {8{s_axis_data[23]}} : 8'h00;

        upscaled = {ext_bits, msb_fwd, s_axis_data[22:0]};
    end

    // Single pipeline register stage with standard valid/ready handshake
    assign s_axis_ready = ~m_axis_valid | m_axis_ready;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            m_axis_valid <= 1'b0;
            m_axis_data  <= 32'd0;
        end else begin
            if (s_axis_ready) begin
                m_axis_valid <= s_axis_valid;
                if (s_axis_valid) begin
                    m_axis_data <= upscaled;
                end
            end
        end
    end

endmodule
