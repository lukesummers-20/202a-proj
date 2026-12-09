// axis_joiner.sv
// Merges three AXI-Stream inputs onto one AXI-Stream output.
// Fixed-priority selection (1 > 2 > 3) through a 4-state FSM, with a
// single-entry output register that holds data while m_axis_tready is low.

module axis_joiner (
    input  logic       clk,
    input  logic       rst,            // asynchronous, active-high

    // AXI-Stream input 1
    input  logic [7:0] s_axis_tdata_1,
    input  logic       s_axis_tvalid_1,
    output logic       s_axis_tready_1,
    input  logic       s_axis_tlast_1,

    // AXI-Stream input 2
    input  logic [7:0] s_axis_tdata_2,
    input  logic       s_axis_tvalid_2,
    output logic       s_axis_tready_2,
    input  logic       s_axis_tlast_2,

    // AXI-Stream input 3
    input  logic [7:0] s_axis_tdata_3,
    input  logic       s_axis_tvalid_3,
    output logic       s_axis_tready_3,
    input  logic       s_axis_tlast_3,

    // Merged AXI-Stream output
    output logic [7:0] m_axis_tdata,
    output logic       m_axis_tvalid,
    input  logic       m_axis_tready,
    output logic       m_axis_tlast,
    output logic [1:0] m_axis_tuser,

    output logic       busy
);

    // Tags identifying the originating stream
    localparam logic [1:0] TAG_ID_1 = 2'h1;
    localparam logic [1:0] TAG_ID_2 = 2'h2;
    localparam logic [1:0] TAG_ID_3 = 2'h3;

    // FSM states
    localparam logic [1:0] STATE_IDLE = 2'd0;
    localparam logic [1:0] STATE_1    = 2'd1;
    localparam logic [1:0] STATE_2    = 2'd2;
    localparam logic [1:0] STATE_3    = 2'd3;

    logic [1:0] state, next_state;

    // Multiplexed view of the currently selected input
    logic [7:0] sel_data;
    logic       sel_valid;
    logic       sel_last;
    logic [1:0] sel_tag;

    // Output buffer control
    logic       o_valid;
    logic [7:0] o_data;
    logic       o_last;
    logic [1:0] o_user;
    logic       temp;        // output data is being held due to backpressure

    logic       out_ready;   // output register can accept a new beat
    logic       sel_fire;    // selected input beat is transferred into output register

    // ------------------------------------------------------------------
    // Input multiplexer
    // ------------------------------------------------------------------
    always_comb begin
        case (state)
            STATE_1: begin
                sel_data  = s_axis_tdata_1;
                sel_valid = s_axis_tvalid_1;
                sel_last  = s_axis_tlast_1;
                sel_tag   = TAG_ID_1;
            end
            STATE_2: begin
                sel_data  = s_axis_tdata_2;
                sel_valid = s_axis_tvalid_2;
                sel_last  = s_axis_tlast_2;
                sel_tag   = TAG_ID_2;
            end
            STATE_3: begin
                sel_data  = s_axis_tdata_3;
                sel_valid = s_axis_tvalid_3;
                sel_last  = s_axis_tlast_3;
                sel_tag   = TAG_ID_3;
            end
            default: begin
                sel_data  = 8'h00;
                sel_valid = 1'b0;
                sel_last  = 1'b0;
                sel_tag   = 2'h0;
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Handshake logic
    // ------------------------------------------------------------------
    assign out_ready = ~o_valid | m_axis_tready;
    assign sel_fire  = (state != STATE_IDLE) && sel_valid && out_ready;

    // Only the active stream is acknowledged
    assign s_axis_tready_1 = (state == STATE_1) && out_ready;
    assign s_axis_tready_2 = (state == STATE_2) && out_ready;
    assign s_axis_tready_3 = (state == STATE_3) && out_ready;

    // ------------------------------------------------------------------
    // FSM next-state logic
    // Fixed priority: stream 1 > stream 2 > stream 3
    // ------------------------------------------------------------------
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
            STATE_1: if (sel_fire && sel_last) next_state = STATE_IDLE;
            STATE_2: if (sel_fire && sel_last) next_state = STATE_IDLE;
            STATE_3: if (sel_fire && sel_last) next_state = STATE_IDLE;
            default: next_state = STATE_IDLE;
        endcase
    end

    // ------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state   <= STATE_IDLE;
            o_valid <= 1'b0;
            o_data  <= 8'h00;
            o_last  <= 1'b0;
            o_user  <= 2'h0;
            temp    <= 1'b0;
        end else begin
            state <= next_state;

            // Output buffer: load on transfer, clear when drained
            if (sel_fire) begin
                o_valid <= 1'b1;
                o_data  <= sel_data;
                o_last  <= sel_last;
                o_user  <= sel_tag;
            end else if (m_axis_tready) begin
                o_valid <= 1'b0;
            end

            // Flag indicating data is retained due to stalled output
            temp <= o_valid & ~m_axis_tready;
        end
    end

    // ------------------------------------------------------------------
    // Outputs
    // ------------------------------------------------------------------
    assign m_axis_tdata  = o_data;
    assign m_axis_tvalid = o_valid;
    assign m_axis_tlast  = o_last;
    assign m_axis_tuser  = o_user;
    assign busy          = (state != STATE_IDLE) | o_valid;

endmodule
