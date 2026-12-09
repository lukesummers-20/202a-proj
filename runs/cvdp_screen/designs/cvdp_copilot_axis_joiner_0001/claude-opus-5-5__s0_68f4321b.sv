module axis_joiner (
    input  wire        clk,
    input  wire        rst,

    input  wire [7:0]  s_axis_tdata_1,
    input  wire        s_axis_tvalid_1,
    output wire        s_axis_tready_1,
    input  wire        s_axis_tlast_1,

    input  wire [7:0]  s_axis_tdata_2,
    input  wire        s_axis_tvalid_2,
    output wire        s_axis_tready_2,
    input  wire        s_axis_tlast_2,

    input  wire [7:0]  s_axis_tdata_3,
    input  wire        s_axis_tvalid_3,
    output wire        s_axis_tready_3,
    input  wire        s_axis_tlast_3,

    output wire [7:0]  m_axis_tdata,
    output wire        m_axis_tvalid,
    input  wire        m_axis_tready,
    output wire        m_axis_tlast,
    output wire [1:0]  m_axis_tuser,

    output wire        busy
);

    localparam [1:0] TAG_ID_1 = 2'h1;
    localparam [1:0] TAG_ID_2 = 2'h2;
    localparam [1:0] TAG_ID_3 = 2'h3;

    localparam [1:0] STATE_IDLE = 2'd0;
    localparam [1:0] STATE_1    = 2'd1;
    localparam [1:0] STATE_2    = 2'd2;
    localparam [1:0] STATE_3    = 2'd3;

    reg [1:0] state_reg, state_next;

    // internal (pre-output-register) stream
    reg  [7:0] m_axis_tdata_int;
    reg        m_axis_tvalid_int;
    reg        m_axis_tlast_int;
    reg  [1:0] m_axis_tuser_int;
    reg        m_axis_tready_int_reg;
    wire       m_axis_tready_int_early;

    // output registers
    reg  [7:0] m_axis_tdata_reg;
    reg        m_axis_tvalid_reg, m_axis_tvalid_next;
    reg        m_axis_tlast_reg;
    reg  [1:0] m_axis_tuser_reg;

    // temp (skid) registers
    reg  [7:0] temp_tdata_reg;
    reg        temp_tvalid_reg, temp_tvalid_next;
    reg        temp_tlast_reg;
    reg  [1:0] temp_tuser_reg;

    reg store_input_to_output;
    reg store_input_to_temp;
    reg store_temp_to_output;

    // ready to inputs: only the active stream
    assign s_axis_tready_1 = (state_reg == STATE_1) && m_axis_tready_int_reg;
    assign s_axis_tready_2 = (state_reg == STATE_2) && m_axis_tready_int_reg;
    assign s_axis_tready_3 = (state_reg == STATE_3) && m_axis_tready_int_reg;

    assign busy = (state_reg != STATE_IDLE);

    // MUX
    always @(*) begin
        m_axis_tdata_int  = 8'd0;
        m_axis_tvalid_int = 1'b0;
        m_axis_tlast_int  = 1'b0;
        m_axis_tuser_int  = 2'd0;
        case (state_reg)
            STATE_1: begin
                m_axis_tdata_int  = s_axis_tdata_1;
                m_axis_tvalid_int = s_axis_tvalid_1 && m_axis_tready_int_reg;
                m_axis_tlast_int  = s_axis_tlast_1;
                m_axis_tuser_int  = TAG_ID_1;
            end
            STATE_2: begin
                m_axis_tdata_int  = s_axis_tdata_2;
                m_axis_tvalid_int = s_axis_tvalid_2 && m_axis_tready_int_reg;
                m_axis_tlast_int  = s_axis_tlast_2;
                m_axis_tuser_int  = TAG_ID_2;
            end
            STATE_3: begin
                m_axis_tdata_int  = s_axis_tdata_3;
                m_axis_tvalid_int = s_axis_tvalid_3 && m_axis_tready_int_reg;
                m_axis_tlast_int  = s_axis_tlast_3;
                m_axis_tuser_int  = TAG_ID_3;
            end
            default: ;
        endcase
    end

    // FSM next state
    always @(*) begin
        state_next = state_reg;
        case (state_reg)
            STATE_IDLE: begin
                if (s_axis_tvalid_1)      state_next = STATE_1;
                else if (s_axis_tvalid_2) state_next = STATE_2;
                else if (s_axis_tvalid_3) state_next = STATE_3;
            end
            STATE_1: if (s_axis_tvalid_1 && s_axis_tready_1 && s_axis_tlast_1) state_next = STATE_IDLE;
            STATE_2: if (s_axis_tvalid_2 && s_axis_tready_2 && s_axis_tlast_2) state_next = STATE_IDLE;
            STATE_3: if (s_axis_tvalid_3 && s_axis_tready_3 && s_axis_tlast_3) state_next = STATE_IDLE;
            default: state_next = STATE_IDLE;
        endcase
    end

    // output buffering
    assign m_axis_tready_int_early = m_axis_tready ||
                                     (!temp_tvalid_reg && (!m_axis_tvalid_reg || !m_axis_tvalid_int));

    always @(*) begin
        m_axis_tvalid_next    = m_axis_tvalid_reg;
        temp_tvalid_next      = temp_tvalid_reg;
        store_input_to_output = 1'b0;
        store_input_to_temp   = 1'b0;
        store_temp_to_output  = 1'b0;

        if (m_axis_tready_int_reg) begin
            if (m_axis_tready || !m_axis_tvalid_reg) begin
                m_axis_tvalid_next    = m_axis_tvalid_int;
                store_input_to_output = 1'b1;
            end else begin
                temp_tvalid_next    = m_axis_tvalid_int;
                store_input_to_temp = 1'b1;
            end
        end else if (m_axis_tready) begin
            m_axis_tvalid_next   = temp_tvalid_reg;
            temp_tvalid_next     = 1'b0;
            store_temp_to_output = 1'b1;
        end
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state_reg             <= STATE_IDLE;
            m_axis_tready_int_reg <= 1'b0;
            m_axis_tvalid_reg     <= 1'b0;
            m_axis_tdata_reg      <= 8'd0;
            m_axis_tlast_reg      <= 1'b0;
            m_axis_tuser_reg      <= 2'd0;
            temp_tvalid_reg       <= 1'b0;
            temp_tdata_reg        <= 8'd0;
            temp_tlast_reg        <= 1'b0;
            temp_tuser_reg        <= 2'd0;
        end else begin
            state_reg             <= state_next;
            m_axis_tready_int_reg <= m_axis_tready_int_early;
            m_axis_tvalid_reg     <= m_axis_tvalid_next;
            temp_tvalid_reg       <= temp_tvalid_next;

            if (store_input_to_output) begin
                m_axis_tdata_reg <= m_axis_tdata_int;
                m_axis_tlast_reg <= m_axis_tlast_int;
                m_axis_tuser_reg <= m_axis_tuser_int;
            end else if (store_temp_to_output) begin
                m_axis_tdata_reg <= temp_tdata_reg;
                m_axis_tlast_reg <= temp_tlast_reg;
                m_axis_tuser_reg <= temp_tuser_reg;
            end

            if (store_input_to_temp) begin
                temp_tdata_reg <= m_axis_tdata_int;
                temp_tlast_reg <= m_axis_tlast_int;
                temp_tuser_reg <= m_axis_tuser_int;
            end
        end
    end

    assign m_axis_tdata  = m_axis_tdata_reg;
    assign m_axis_tvalid = m_axis_tvalid_reg;
    assign m_axis_tlast  = m_axis_tlast_reg;
    assign m_axis_tuser  = m_axis_tuser_reg;

endmodule
