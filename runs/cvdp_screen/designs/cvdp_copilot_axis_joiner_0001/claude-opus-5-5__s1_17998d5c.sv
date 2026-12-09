module axis_joiner #(
    parameter int        DATA_WIDTH = 8,
    parameter logic [1:0] TAG_ID_1  = 2'h1,
    parameter logic [1:0] TAG_ID_2  = 2'h2,
    parameter logic [1:0] TAG_ID_3  = 2'h3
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
    output logic [1:0]            m_axis_tuser,

    output logic                  busy
);

    typedef enum logic [1:0] {
        STATE_IDLE = 2'd0,
        STATE_1    = 2'd1,
        STATE_2    = 2'd2,
        STATE_3    = 2'd3
    } state_t;

    state_t state;

    // Muxed input signals
    logic [DATA_WIDTH-1:0] mux_tdata;
    logic                  mux_tvalid;
    logic                  mux_tlast;
    logic [1:0]            mux_tuser;

    // Temp (skid) buffer
    logic                  temp;
    logic [DATA_WIDTH-1:0] temp_tdata;
    logic                  temp_tlast;
    logic [1:0]            temp_tuser;

    logic                  in_ready;
    logic                  accept;

    // MUX
    always_comb begin
        mux_tdata  = '0;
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

    // Ready only when temp buffer is empty
    assign in_ready        = ~temp;
    assign s_axis_tready_1 = (state == STATE_1) && in_ready;
    assign s_axis_tready_2 = (state == STATE_2) && in_ready;
    assign s_axis_tready_3 = (state == STATE_3) && in_ready;

    assign accept = (state != STATE_IDLE) && mux_tvalid && in_ready;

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

    // Output register + temp buffering
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            m_axis_tdata  <= '0;
            m_axis_tvalid <= 1'b0;
            m_axis_tlast  <= 1'b0;
            m_axis_tuser  <= 2'b00;
            temp          <= 1'b0;
            temp_tdata    <= '0;
            temp_tlast    <= 1'b0;
            temp_tuser    <= 2'b00;
        end else begin
            if (m_axis_tready || !m_axis_tvalid) begin
                // Output slot is free this cycle
                if (temp) begin
                    m_axis_tdata  <= temp_tdata;
                    m_axis_tlast  <= temp_tlast;
                    m_axis_tuser  <= temp_tuser;
                    m_axis_tvalid <= 1'b1;
                    temp          <= 1'b0;
                end else if (accept) begin
                    m_axis_tdata  <= mux_tdata;
                    m_axis_tlast  <= mux_tlast;
                    m_axis_tuser  <= mux_tuser;
                    m_axis_tvalid <= 1'b1;
                end else begin
                    m_axis_tvalid <= 1'b0;
                end
            end else begin
                // Output stalled: store incoming data in temp buffer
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
