module axis_joiner (
    input  logic        clk,
    input  logic        rst,

    // AXI Stream input 1
    input  logic [7:0]  s_axis_tdata_1,
    input  logic        s_axis_tvalid_1,
    output logic        s_axis_tready_1,
    input  logic        s_axis_tlast_1,

    // AXI Stream input 2
    input  logic [7:0]  s_axis_tdata_2,
    input  logic        s_axis_tvalid_2,
    output logic        s_axis_tready_2,
    input  logic        s_axis_tlast_2,

    // AXI Stream input 3
    input  logic [7:0]  s_axis_tdata_3,
    input  logic        s_axis_tvalid_3,
    output logic        s_axis_tready_3,
    input  logic        s_axis_tlast_3,

    // Merged AXI Stream output
    output logic [7:0]  m_axis_tdata,
    output logic        m_axis_tvalid,
    input  logic        m_axis_tready,
    output logic        m_axis_tlast,
    output logic [1:0]  m_axis_tuser,

    // Status
    output logic        busy
);

    // Source tags
    localparam logic [1:0] TAG_ID_1 = 2'h1;
    localparam logic [1:0] TAG_ID_2 = 2'h2;
    localparam logic [1:0] TAG_ID_3 = 2'h3;

    // FSM states
    typedef enum logic [1:0] {
        STATE_IDLE = 2'd0,
        STATE_1    = 2'd1,
        STATE_2    = 2'd2,
        STATE_3    = 2'd3
    } state_t;

    state_t state, next_state;

    // Output buffer flag: holds a beat that has not yet been accepted
    logic temp;

    // Muxed source signals for the active state
    logic [7:0] mux_tdata;
    logic       mux_tvalid;
    logic       mux_tlast;
    logic [1:0] mux_tuser;

    logic can_load;   // output buffer can accept a new beat
    logic fire;       // beat transferred from active input into output buffer

    assign can_load = ~temp | m_axis_tready;

    // Input multiplexer
    always_comb begin
        case (state)
            STATE_1: begin
                mux_tdata  = s_axis_tdata_1;
                mux_tvalid = s_axis_tvalid_1;
                mux_tlast  = s_axis_tlast_1;
                mux_tuser  = TAG_ID_1;
            end
            STATE_2: begin
                mux_tdata  = s_axis_tdata_2;
                mux_tvalid = s_axis_tvalid_2;
                mux_tlast  = s_axis_tlast_2;
                mux_tuser  = TAG_ID_2;
            end
            STATE_3: begin
                mux_tdata  = s_axis_tdata_3;
                mux_tvalid = s_axis_tvalid_3;
                mux_tlast  = s_axis_tlast_3;
                mux_tuser  = TAG_ID_3;
            end
            default: begin
                mux_tdata  = 8'h00;
                mux_tvalid = 1'b0;
                mux_tlast  = 1'b0;
                mux_tuser  = 2'b00;
            end
        endcase
    end

    assign fire = (state != STATE_IDLE) && mux_tvalid && can_load;

    // Input tready: only the active stream is acknowledged
    assign s_axis_tready_1 = (state == STATE_1) && can_load;
    assign s_axis_tready_2 = (state == STATE_2) && can_load;
    assign s_axis_tready_3 = (state == STATE_3) && can_load;

    // FSM next-state logic (priority: 1 > 2 > 3)
    always_comb begin
        next_state = state;
        case (state)
            STATE_IDLE: begin
                if (s_axis_tvalid_1)
                    next_state = STATE_1;
                else if (s_axis_tvalid_2)
                    next_state = STATE_2;
                else if (s_axis_tvalid_3)
                    next_state = STATE_3;
            end
            STATE_1: begin
                if (fire && mux_tlast)
                    next_state = STATE_IDLE;
            end
            STATE_2: begin
                if (fire && mux_tlast)
                    next_state = STATE_IDLE;
            end
            STATE_3: begin
                if (fire && mux_tlast)
                    next_state = STATE_IDLE;
            end
            default: next_state = STATE_IDLE;
        endcase
    end

    // State and output buffer registers
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state       <= STATE_IDLE;
            temp        <= 1'b0;
            m_axis_tdata <= 8'h00;
            m_axis_tlast <= 1'b0;
            m_axis_tuser <= 2'b00;
        end else begin
            state <= next_state;

            if (fire) begin
                // Load new beat into output buffer
                m_axis_tdata <= mux_tdata;
                m_axis_tlast <= mux_tlast;
                m_axis_tuser <= mux_tuser;
                temp         <= 1'b1;
            end else if (temp && m_axis_tready) begin
                // Buffered beat consumed, no replacement
                temp <= 1'b0;
            end
        end
    end

    assign m_axis_tvalid = temp;
    assign busy          = (state != STATE_IDLE) || temp;

endmodule
