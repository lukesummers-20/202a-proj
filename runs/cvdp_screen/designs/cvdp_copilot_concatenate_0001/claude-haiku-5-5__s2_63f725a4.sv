module enhanced_fsm_signal_processor (
    input  wire       i_clk,
    input  wire       i_rst_n,
    input  wire       i_enable,
    input  wire       i_clear,
    input  wire       i_ack,
    input  wire       i_fault,
    input  wire [4:0] i_vector_1,
    input  wire [4:0] i_vector_2,
    input  wire [4:0] i_vector_3,
    input  wire [4:0] i_vector_4,
    input  wire [4:0] i_vector_5,
    input  wire [4:0] i_vector_6,
    output wire       o_ready,
    output wire       o_error,
    output wire [1:0] o_fsm_status,
    output reg  [7:0] o_vector_1,
    output reg  [7:0] o_vector_2,
    output reg  [7:0] o_vector_3,
    output reg  [7:0] o_vector_4
);

    // FSM state encodings
    localparam [1:0] S_IDLE    = 2'b00;
    localparam [1:0] S_PROCESS = 2'b01;
    localparam [1:0] S_READY   = 2'b10;
    localparam [1:0] S_FAULT   = 2'b11;

    reg [1:0] state;
    reg [1:0] next_state;

    // 32-bit processing bus: six 5-bit vectors (30 bits) + two '1' LSBs
    wire [29:0] concat_bus = {i_vector_1, i_vector_2, i_vector_3,
                              i_vector_4, i_vector_5, i_vector_6};
    wire [31:0] proc_bus   = {concat_bus, 2'b11};

    // Status outputs derived from registered state
    assign o_fsm_status = state;
    assign o_ready      = (state == S_READY);
    assign o_error      = (state == S_FAULT);

    // Sequential state and output register update
    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state     <= S_IDLE;
            o_vector_1 <= 8'd0;
            o_vector_2 <= 8'd0;
            o_vector_3 <= 8'd0;
            o_vector_4 <= 8'd0;
        end else begin
            state <= next_state;

            if (i_fault) begin
                // Fault takes precedence over everything else
                o_vector_1 <= 8'd0;
                o_vector_2 <= 8'd0;
                o_vector_3 <= 8'd0;
                o_vector_4 <= 8'd0;
            end else begin
                case (state)
                    S_IDLE: begin
                        if (i_clear) begin
                            o_vector_1 <= 8'd0;
                            o_vector_2 <= 8'd0;
                            o_vector_3 <= 8'd0;
                            o_vector_4 <= 8'd0;
                        end
                    end

                    S_PROCESS: begin
                        o_vector_1 <= proc_bus[31:24];
                        o_vector_2 <= proc_bus[23:16];
                        o_vector_3 <= proc_bus[15:8];
                        o_vector_4 <= proc_bus[7:0];
                    end

                    S_READY: begin
                        if (i_clear) begin
                            o_vector_1 <= 8'd0;
                            o_vector_2 <= 8'd0;
                            o_vector_3 <= 8'd0;
                            o_vector_4 <= 8'd0;
                        end
                    end

                    S_FAULT: begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end

                    default: begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end
                endcase
            end
        end
    end

    // Next-state logic
    always @(*) begin
        next_state = state;

        if (i_fault) begin
            // Fault has highest priority in all states
            next_state = S_FAULT;
        end else begin
            case (state)
                S_IDLE: begin
                    if (i_enable)
                        next_state = S_PROCESS;
                end

                S_PROCESS: begin
                    next_state = S_READY;
                end

                S_READY: begin
                    if (i_ack)
                        next_state = S_IDLE;
                end

                S_FAULT: begin
                    if (i_clear)
                        next_state = S_IDLE;
                end

                default: begin
                    next_state = S_IDLE;
                end
            endcase
        end
    end

endmodule
