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
    input  logic        m_axis_ready,
    output logic [31:0] m_axis_data
);

    logic [31:0] upscaled;

    always_comb begin
        if (dfmt_enable) begin
            upscaled[23]    = dfmt_type ? ~s_axis_data[23] : s_axis_data[23];
            upscaled[22:0]  = s_axis_data[22:0];
            upscaled[31:24] = {8{dfmt_se & s_axis_data[23]}};
        end else begin
            upscaled = {8'h00, s_axis_data};
        end
    end

    // Single pipeline register stage with ready/valid handshake
    assign s_axis_ready = ~m_axis_valid | m_axis_ready;

    always_ff @(posedge clk) begin
        if (!resetn) begin
            m_axis_valid <= 1'b0;
            m_axis_data  <= 32'd0;
        end else if (s_axis_ready) begin
            m_axis_valid <= s_axis_valid;
            if (s_axis_valid) begin
                m_axis_data <= upscaled;
            end
        end
    end

endmodule
