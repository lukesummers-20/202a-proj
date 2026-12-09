// rtl/axis_joiner.sv
// Merges three AXI Stream inputs (8-bit) into one AXI Stream output.
// Fixed-priority selection (1 > 2 > 3) with packet-level locking (until tlast).
// A registered output stage holds data while m_axis_tready is deasserted,
// so no beat is lost or duplicated under backpressure.

module axis_joiner (
    input  logic       clk,
    input  logic       rst,               // asynchronous, active-high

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

    // Tags identifying the originating stream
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

    // Output stage registers
    logic [7:0] m_data_q;
    logic       m_valid_q;
    logic       m_last_q;
    logic [1:0] m_user_q;
    logic       temp;                      // set while output is stalled with valid data

    // MUX: selected input of the active state
    logic [7:0] mux_data;
    logic       mux_valid;
    logic       mux_last;
    logic [1:0] mux_user;

    logic       out_can_load;              // output stage can accept a new beat
    logic       xfer;                      // beat accepted from active input this cycle

    // ------------------------------------------------------------------
    // Multiplexer based on FSM state
    // ------------------------------------------------------------------
    always_comb begin
        case (state)
            STATE_1: begin
                mux_data  = s_axis_tdata_1;
                mux_valid = s_axis_tvalid_1;
                mux_last  = s_axis_tlast_1;
                mux_user  = TAG_ID_1;
            end
            STATE_2: begin
                mux_data  = s_axis_tdata_2;
                mux_valid = s_axis_tvalid_2;
                mux_last  = s_axis_tlast_2;
                mux_user  = TAG_ID_2;
            end
            STATE_3: begin
                mux_data  = s_axis_tdata_3;
                mux_valid = s_axis_tvalid_3;
                mux_last  = s_axis_tlast_3;
                mux_user  = TAG_ID_3;
            end
            default: begin
                mux_data  = 8'h00;
                mux_valid = 1'b0;
                mux_last  = 1'b0;
                mux_user  = 2'b00;
            end
        endcase
    end

    // ------------------------------------------------------------------
    // Handshake control
    // ------------------------------------------------------------------
    assign out_can_load = ~m_valid_q | m_axis_tready;
    assign xfer         = (state != STATE_IDLE) & mux_valid & out_can_load;

    // Only the active stream is acknowledged
    assign s_axis_tready_1 = (state == STATE_1) & out_can_load;
    assign s_axis_tready_2 = (state == STATE_2) & out_can_load;
    assign s_axis_tready_3 = (state == STATE_3) & out_can_load;

    // ------------------------------------------------------------------
    // FSM: next-state logic (fixed priority 1 > 2 > 3, lock until tlast)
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
            STATE_1: if (xfer && mux_last) next_state = STATE_IDLE;
            STATE_2: if (xfer && mux_last) next_state = STATE_IDLE;
            STATE_3: if (xfer && mux_last) next_state = STATE_IDLE;
            default: next_state = STATE_IDLE;
        endcase
    end

    // ------------------------------------------------------------------
    // Sequential logic: FSM state, output register stage, temp flag
    // ------------------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state     <= STATE_IDLE;
            m_data_q  <= 8'h00;
            m_valid_q <= 1'b0;
            m_last_q  <= 1'b0;
            m_user_q  <= 2'b00;
            temp      <= 1'b0;
        end else begin
            state <= next_state;

            if (xfer) begin
                // Load new beat into output stage
                m_data_q  <= mux_data;
                m_valid_q <= 1'b1;
                m_last_q  <= mux_last;
                m_user_q  <= mux_user;
            end else if (m_axis_tready) begin
                // Current beat consumed, nothing new to load
                m_valid_q <= 1'b0;
            end
            // Otherwise (stalled with valid data): hold all output registers

            // Flag indicating data is retained because output is stalled
            temp <= m_valid_q & ~m_axis_tready;
        end
    end

    // ------------------------------------------------------------------
    // Output and status assignments
    // ------------------------------------------------------------------
    assign m_axis_tdata  = m_data_q;
    assign m_axis_tvalid = m_valid_q;
    assign m_axis_tlast  = m_last_q;
    assign m_axis_tuser  = m_user_q;

    assign busy = (state != STATE_IDLE) | m_valid_q;

endmodule
