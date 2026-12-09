// ============================================================================
// Module: axis_joiner
// Description: Merges three 8-bit AXI Stream inputs into one AXI Stream output.
//   - Fixed priority selection (1 > 2 > 3) from IDLE state.
//   - Packet-level lock: the selected input owns the output until tlast.
//   - Output register stage holds data during m_axis_tready backpressure,
//     so no beat is lost or duplicated.
//   - tuser carries the source TAG_ID (1, 2, or 3).
//   - busy is asserted while a packet is in progress or output data is pending.
// ============================================================================
module axis_joiner (
    input  logic       clk,
    input  logic       rst,              // Asynchronous active-high reset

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

    // Status
    output logic       busy
);

    // ------------------------------------------------------------------------
    // Parameters / tags
    // ------------------------------------------------------------------------
    localparam logic [1:0] TAG_ID_1 = 2'h1;
    localparam logic [1:0] TAG_ID_2 = 2'h2;
    localparam logic [1:0] TAG_ID_3 = 2'h3;

    typedef enum logic [1:0] {
        STATE_IDLE = 2'd0,
        STATE_1    = 2'd1,
        STATE_2    = 2'd2,
        STATE_3    = 2'd3
    } state_t;

    state_t state, state_n;

    // ------------------------------------------------------------------------
    // Input MUX (selected by FSM state)
    // ------------------------------------------------------------------------
    logic [7:0] mux_tdata;
    logic       mux_tvalid;
    logic       mux_tlast;
    logic [1:0] mux_tuser;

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

    // ------------------------------------------------------------------------
    // Output stage (holding register) and handshake
    // ------------------------------------------------------------------------
    logic       out_valid;
    logic [7:0] out_data;
    logic       out_last;
    logic [1:0] out_user;

    // The output register can accept a new beat when it is empty or being drained
    logic can_load;
    assign can_load = ~out_valid | m_axis_tready;

    // Beat transferred from the selected input into the output register
    logic in_xfer;
    assign in_xfer = mux_tvalid & can_load;

    // Input ready: only the active stream is acknowledged
    assign s_axis_tready_1 = (state == STATE_1) & can_load;
    assign s_axis_tready_2 = (state == STATE_2) & can_load;
    assign s_axis_tready_3 = (state == STATE_3) & can_load;

    // Output assignments
    assign m_axis_tdata  = out_data;
    assign m_axis_tvalid = out_valid;
    assign m_axis_tlast  = out_last;
    assign m_axis_tuser  = out_user;

    // Busy: packet in progress or data pending in output register
    assign busy = (state != STATE_IDLE) | out_valid;

    // ------------------------------------------------------------------------
    // FSM: next-state logic
    // ------------------------------------------------------------------------
    always_comb begin
        state_n = state;
        case (state)
            STATE_IDLE: begin
                if (s_axis_tvalid_1)
                    state_n = STATE_1;
                else if (s_axis_tvalid_2)
                    state_n = STATE_2;
                else if (s_axis_tvalid_3)
                    state_n = STATE_3;
            end
            STATE_1, STATE_2, STATE_3: begin
                // Hold ownership of the output until the packet's tlast is transferred
                if (in_xfer && mux_tlast)
                    state_n = STATE_IDLE;
            end
            default: state_n = STATE_IDLE;
        endcase
    end

    // ------------------------------------------------------------------------
    // Sequential logic
    // ------------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state      <= STATE_IDLE;
            out_valid  <= 1'b0;
            out_data   <= 8'h00;
            out_last   <= 1'b0;
            out_user   <= 2'h0;
        end
        else begin
            state <= state_n;

            if (can_load) begin
                if (in_xfer) begin
                    out_valid <= 1'b1;
                    out_data  <= mux_tdata;
                    out_last  <= mux_tlast;
                    out_user  <= mux_tuser;
                end
                else begin
                    out_valid <= 1'b0;
                end
            end
            // When can_load is low (output stalled), out_* hold their values
        end
    end

endmodule
