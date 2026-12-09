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

    // Merged AXI Stream output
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

    state_t state, next_state;

    // Output holding register (skid/stall storage)
    logic [7:0] out_data;
    logic       out_valid;
    logic       out_last;
    logic [1:0] out_user;
    logic       temp;   // output stalled while holding valid data

    // Muxed input selection
    logic [7:0] mux_tdata;
    logic       mux_tvalid;
    logic       mux_tlast;
    logic [1:0] mux_tuser;

    // Output stage can accept a new beat
    logic out_free;
    logic accept;

    assign out_free = ~out_valid | m_axis_tready;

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
                mux_tuser  = 2'h0;
            end
        endcase
    end

    // Only the active input stream is acknowledged
    assign accept = (state != STATE_IDLE) && mux_tvalid && out_free;

    assign s_axis_tready_1 = (state == STATE_1) && out_free;
    assign s_axis_tready_2 = (state == STATE_2) && out_free;
    assign s_axis_tready_3 = (state == STATE_3) && out_free;

    // FSM next-state logic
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
                if (accept && mux_tlast)
                    next_state = STATE_IDLE;
            end
            STATE_2: begin
                if (accept && mux_tlast)
                    next_state = STATE_IDLE;
            end
            STATE_3: begin
                if (accept && mux_tlast)
                    next_state = STATE_IDLE;
            end
            default: next_state = STATE_IDLE;
        endcase
    end

    // Sequential logic
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state     <= STATE_IDLE;
            out_data  <= 8'h00;
            out_valid <= 1'b0;
            out_last  <= 1'b0;
            out_user  <= 2'h0;
            temp      <= 1'b0;
        end else begin
            state <= next_state;
            temp  <= out_valid & ~m_axis_tready;

            if (out_free) begin
                if (accept) begin
                    out_data  <= mux_tdata;
                    out_valid <= 1'b1;
                    out_last  <= mux_tlast;
                    out_user  <= mux_tuser;
                end else begin
                    out_valid <= 1'b0;
                end
            end
        end
    end

    // Outputs
    assign m_axis_tdata  = out_data;
    assign m_axis_tvalid = out_valid;
    assign m_axis_tlast  = out_last;
    assign m_axis_tuser  = out_user;
    assign busy          = (state != STATE_IDLE) | out_valid;

endmodule
