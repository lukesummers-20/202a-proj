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

    state_t state;

    // Output registers
    logic [7:0] m_tdata_reg;
    logic       m_tvalid_reg;
    logic       m_tlast_reg;
    logic [1:0] m_tuser_reg;

    // Temporary (stall) buffer
    logic [7:0] temp_tdata;
    logic       temp_tlast;
    logic [1:0] temp_tuser;
    logic       temp;

    // Muxed input
    logic [7:0] mux_tdata;
    logic       mux_tvalid;
    logic       mux_tlast;
    logic [1:0] mux_tuser;
    logic       mux_tready;
    logic       accept;

    always_comb begin
        mux_tdata  = 8'h00;
        mux_tvalid = 1'b0;
        mux_tlast  = 1'b0;
        mux_tuser  = 2'b00;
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

    // Accept new data only when the temp buffer is empty
    assign mux_tready = (state != STATE_IDLE) && !temp;
    assign accept     = mux_tvalid && mux_tready;

    assign s_axis_tready_1 = (state == STATE_1) && mux_tready;
    assign s_axis_tready_2 = (state == STATE_2) && mux_tready;
    assign s_axis_tready_3 = (state == STATE_3) && mux_tready;

    assign m_axis_tdata  = m_tdata_reg;
    assign m_axis_tvalid = m_tvalid_reg;
    assign m_axis_tlast  = m_tlast_reg;
    assign m_axis_tuser  = m_tuser_reg;

    assign busy = (state != STATE_IDLE);

    // FSM
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= STATE_IDLE;
        end else begin
            case (state)
                STATE_IDLE: begin
                    if (s_axis_tvalid_1)      state <= STATE_1;
                    else if (s_axis_tvalid_2) state <= STATE_2;
                    else if (s_axis_tvalid_3) state <= STATE_3;
                end
                STATE_1, STATE_2, STATE_3: begin
                    if (accept && mux_tlast) state <= STATE_IDLE;
                end
                default: state <= STATE_IDLE;
            endcase
        end
    end

    // Datapath with stall buffering
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            m_tdata_reg  <= 8'h00;
            m_tvalid_reg <= 1'b0;
            m_tlast_reg  <= 1'b0;
            m_tuser_reg  <= 2'b00;
            temp_tdata   <= 8'h00;
            temp_tlast   <= 1'b0;
            temp_tuser   <= 2'b00;
            temp         <= 1'b0;
        end else begin
            if (m_axis_tready || !m_tvalid_reg) begin
                if (temp) begin
                    m_tdata_reg  <= temp_tdata;
                    m_tlast_reg  <= temp_tlast;
                    m_tuser_reg  <= temp_tuser;
                    m_tvalid_reg <= 1'b1;
                    temp         <= 1'b0;
                end else if (accept) begin
                    m_tdata_reg  <= mux_tdata;
                    m_tlast_reg  <= mux_tlast;
                    m_tuser_reg  <= mux_tuser;
                    m_tvalid_reg <= 1'b1;
                end else begin
                    m_tvalid_reg <= 1'b0;
                end
            end else begin
                if (accept) begin
                    temp_tdata <= mux_tdata;
                    temp_tlast <= mux_tlast;
                    temp_tuser <= mux_tuser;
                    temp       <= 1'b1;
                end
            end
        end
    end

endmodule
