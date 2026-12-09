module axis_joiner #(
    parameter int DATA_WIDTH = 8,
    parameter int USER_WIDTH = 2,
    parameter logic [USER_WIDTH-1:0] TAG_ID_1 = 2'h1,
    parameter logic [USER_WIDTH-1:0] TAG_ID_2 = 2'h2,
    parameter logic [USER_WIDTH-1:0] TAG_ID_3 = 2'h3
)(
    input  logic                  clk,
    input  logic                  rst,

    input  logic [DATA_WIDTH-1:0] s_axis_tdata_1,
    input  logic                  s_axis_tvalid_1,
    output logic                  s_axis_tready_1,
    input  logic                  s_axis_tlast_1,

    input  logic [DATA_WIDTH-1:0] s_axis_tdata_2,
    input  logic                  s_axis_tvalid_2,
    output logic                  s_axis_tready_2,
    input  logic                  s_axis_tlast_2,

    input  logic [DATA_WIDTH-1:0] s_axis_tdata_3,
    input  logic                  s_axis_tvalid_3,
    output logic                  s_axis_tready_3,
    input  logic                  s_axis_tlast_3,

    output logic [DATA_WIDTH-1:0] m_axis_tdata,
    output logic                  m_axis_tvalid,
    input  logic                  m_axis_tready,
    output logic                  m_axis_tlast,
    output logic [USER_WIDTH-1:0] m_axis_tuser,

    output logic                  busy
);

    localparam logic [1:0] STATE_IDLE = 2'd0,
                           STATE_1    = 2'd1,
                           STATE_2    = 2'd2,
                           STATE_3    = 2'd3;

    logic [1:0] state_reg, state_next;

    // Output registers
    logic [DATA_WIDTH-1:0] m_tdata_reg;
    logic                  m_tvalid_reg;
    logic                  m_tlast_reg;
    logic [USER_WIDTH-1:0] m_tuser_reg;

    // Temp (stall) buffer
    logic [DATA_WIDTH-1:0] temp_tdata;
    logic                  temp_tlast;
    logic [USER_WIDTH-1:0] temp_tuser;
    logic                  temp;

    // MUX
    logic [DATA_WIDTH-1:0] sel_tdata;
    logic                  sel_tvalid;
    logic                  sel_tlast;
    logic [USER_WIDTH-1:0] sel_tuser;

    always_comb begin
        sel_tdata  = '0;
        sel_tvalid = 1'b0;
        sel_tlast  = 1'b0;
        sel_tuser  = '0;
        case (state_reg)
            STATE_1: begin
                sel_tdata  = s_axis_tdata_1;
                sel_tvalid = s_axis_tvalid_1;
                sel_tlast  = s_axis_tlast_1;
                sel_tuser  = TAG_ID_1;
            end
            STATE_2: begin
                sel_tdata  = s_axis_tdata_2;
                sel_tvalid = s_axis_tvalid_2;
                sel_tlast  = s_axis_tlast_2;
                sel_tuser  = TAG_ID_2;
            end
            STATE_3: begin
                sel_tdata  = s_axis_tdata_3;
                sel_tvalid = s_axis_tvalid_3;
                sel_tlast  = s_axis_tlast_3;
                sel_tuser  = TAG_ID_3;
            end
            default: ;
        endcase
    end

    // Ready generation: only active stream, and only when temp buffer free
    logic in_ready;
    assign in_ready        = (state_reg != STATE_IDLE) && !temp;
    assign s_axis_tready_1 = (state_reg == STATE_1) && !temp;
    assign s_axis_tready_2 = (state_reg == STATE_2) && !temp;
    assign s_axis_tready_3 = (state_reg == STATE_3) && !temp;

    logic accept;
    assign accept = in_ready && sel_tvalid;

    // Next-state logic
    always_comb begin
        state_next = state_reg;
        case (state_reg)
            STATE_IDLE: begin
                if (s_axis_tvalid_1)      state_next = STATE_1;
                else if (s_axis_tvalid_2) state_next = STATE_2;
                else if (s_axis_tvalid_3) state_next = STATE_3;
            end
            STATE_1, STATE_2, STATE_3: begin
                if (accept && sel_tlast) state_next = STATE_IDLE;
            end
            default: state_next = STATE_IDLE;
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state_reg    <= STATE_IDLE;
            m_tdata_reg  <= '0;
            m_tvalid_reg <= 1'b0;
            m_tlast_reg  <= 1'b0;
            m_tuser_reg  <= '0;
            temp_tdata   <= '0;
            temp_tlast   <= 1'b0;
            temp_tuser   <= '0;
            temp         <= 1'b0;
        end else begin
            state_reg <= state_next;

            if (accept) begin
                if (!m_tvalid_reg || m_axis_tready) begin
                    m_tdata_reg  <= sel_tdata;
                    m_tlast_reg  <= sel_tlast;
                    m_tuser_reg  <= sel_tuser;
                    m_tvalid_reg <= 1'b1;
                end else begin
                    // Output stalled: store in temp buffer
                    temp_tdata <= sel_tdata;
                    temp_tlast <= sel_tlast;
                    temp_tuser <= sel_tuser;
                    temp       <= 1'b1;
                end
            end else if (temp) begin
                if (m_axis_tready) begin
                    m_tdata_reg  <= temp_tdata;
                    m_tlast_reg  <= temp_tlast;
                    m_tuser_reg  <= temp_tuser;
                    m_tvalid_reg <= 1'b1;
                    temp         <= 1'b0;
                end
            end else if (m_axis_tready) begin
                m_tvalid_reg <= 1'b0;
            end
        end
    end

    assign m_axis_tdata  = m_tdata_reg;
    assign m_axis_tvalid = m_tvalid_reg;
    assign m_axis_tlast  = m_tlast_reg;
    assign m_axis_tuser  = m_tuser_reg;

    assign busy = (state_reg != STATE_IDLE);

endmodule
