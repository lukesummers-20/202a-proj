module axis_joiner (
    input  logic       clk,
    input  logic       rst,

    // AXI Stream input 1
    input  logic [7:0] s_axis_tdata_1,
    input  logic       s_axis_tvalid_1,
    output logic       s_axis_tready_1,
    input  logic       s_axis_tlast_1,

    // AXI Stream input 2
    input  logic [7:0] s_axis_tdata_2,
    input  logic       s_axis_tvalid_2,
    output logic       s_axis_tready_2,
    input  logic       s_axis_tlast_2,

    // AXI Stream input 3
    input  logic [7:0] s_axis_tdata_3,
    input  logic       s_axis_tvalid_3,
    output logic       s_axis_tready_3,
    input  logic       s_axis_tlast_3,

    // AXI Stream output
    output logic [7:0] m_axis_tdata,
    output logic       m_axis_tvalid,
    input  logic       m_axis_tready,
    output logic       m_axis_tlast,
    output logic [1:0] m_axis_tuser,

    output logic       busy
);

    localparam logic [1:0] TAG_ID_1 = 2'h1;
    localparam logic [1:0] TAG_ID_2 = 2'h2;
    localparam logic [1:0] TAG_ID_3 = 2'h3;

    typedef enum logic [1:0] {
        STATE_IDLE = 2'd0,
        STATE_1    = 2'd1,
        STATE_2    = 2'd2,
        STATE_3    = 2'd3
    } state_t;

    state_t state, state_next;

    // Internal ready (registered, skid-buffer style)
    logic       int_ready;
    logic       int_ready_early;

    // Mux outputs
    logic [7:0] mux_tdata;
    logic       mux_tvalid;
    logic       mux_tlast;
    logic [1:0] mux_tuser;

    // Temporary (buffer) registers
    logic       temp;
    logic [7:0] temp_tdata;
    logic       temp_tlast;
    logic [1:0] temp_tuser;

    logic       accept;

    // ---------------- MUX ----------------
    always_comb begin
        mux_tdata  = 8'h00;
        mux_tvalid = 1'b0;
        mux_tlast  = 1'b0;
        mux_tuser  = 2'h0;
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
            default: ;
        endcase
    end

    assign s_axis_tready_1 = (state == STATE_1) && int_ready;
    assign s_axis_tready_2 = (state == STATE_2) && int_ready;
    assign s_axis_tready_3 = (state == STATE_3) && int_ready;

    assign accept = mux_tvalid && int_ready;

    assign busy = (state != STATE_IDLE);

    // ---------------- FSM ----------------
    always_comb begin
        state_next = state;
        case (state)
            STATE_IDLE: begin
                if (s_axis_tvalid_1)      state_next = STATE_1;
                else if (s_axis_tvalid_2) state_next = STATE_2;
                else if (s_axis_tvalid_3) state_next = STATE_3;
            end
            STATE_1, STATE_2, STATE_3: begin
                if (accept && mux_tlast) state_next = STATE_IDLE;
            end
            default: state_next = STATE_IDLE;
        endcase
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) state <= STATE_IDLE;
        else     state <= state_next;
    end

    // ---------------- Output / buffering ----------------
    assign int_ready_early = m_axis_tready ||
                             (!temp && (!m_axis_tvalid || !mux_tvalid));

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            int_ready     <= 1'b0;
            m_axis_tdata  <= 8'h00;
            m_axis_tvalid <= 1'b0;
            m_axis_tlast  <= 1'b0;
            m_axis_tuser  <= 2'h0;
            temp          <= 1'b0;
            temp_tdata    <= 8'h00;
            temp_tlast    <= 1'b0;
            temp_tuser    <= 2'h0;
        end else begin
            int_ready <= int_ready_early;

            if (accept) begin
                if (m_axis_tready || !m_axis_tvalid) begin
                    m_axis_tdata  <= mux_tdata;
                    m_axis_tvalid <= 1'b1;
                    m_axis_tlast  <= mux_tlast;
                    m_axis_tuser  <= mux_tuser;
                end else begin
                    temp       <= 1'b1;
                    temp_tdata <= mux_tdata;
                    temp_tlast <= mux_tlast;
                    temp_tuser <= mux_tuser;
                end
            end else if (m_axis_tready) begin
                if (temp) begin
                    m_axis_tdata  <= temp_tdata;
                    m_axis_tvalid <= 1'b1;
                    m_axis_tlast  <= temp_tlast;
                    m_axis_tuser  <= temp_tuser;
                    temp          <= 1'b0;
                end else begin
                    m_axis_tvalid <= 1'b0;
                end
            end
        end
    end

endmodule
