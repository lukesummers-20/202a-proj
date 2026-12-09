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
    output reg        o_ready,
    output reg        o_error,
    output reg  [1:0] o_fsm_status,
    output reg  [7:0] o_vector_1,
    output reg  [7:0] o_vector_2,
    output reg  [7:0] o_vector_3,
    output reg  [7:0] o_vector_4
);

    localparam IDLE    = 2'b00;
    localparam PROCESS = 2'b01;
    localparam READY   = 2'b10;
    localparam FAULT   = 2'b11;

    reg [1:0] current_state;
    reg [1:0] next_state;

    wire [31:0] concat_bus = {i_vector_1, i_vector_2, i_vector_3,
                              i_vector_4, i_vector_5, i_vector_6, 2'b11};

    // Next state logic
    always @(*) begin
        next_state = current_state;
        if (i_fault) begin
            next_state = FAULT;
        end else begin
            case (current_state)
                IDLE:    if (i_enable) next_state = PROCESS;
                PROCESS: next_state = READY;
                READY:   if (i_ack) next_state = IDLE;
                FAULT:   if (i_clear) next_state = IDLE;
                default: next_state = IDLE;
            endcase
        end
    end

    // State register
    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n)
            current_state <= IDLE;
        else
            current_state <= next_state;
    end

    // Registered outputs (aligned with state)
    always @(posedge i_clk or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_ready      <= 1'b0;
            o_error      <= 1'b0;
            o_fsm_status <= IDLE;
            o_vector_1   <= 8'd0;
            o_vector_2   <= 8'd0;
            o_vector_3   <= 8'd0;
            o_vector_4   <= 8'd0;
        end else begin
            o_fsm_status <= next_state;
            case (next_state)
                IDLE: begin
                    o_ready <= 1'b0;
                    o_error <= 1'b0;
                    if (i_clear) begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end
                end
                PROCESS: begin
                    o_ready    <= 1'b0;
                    o_error    <= 1'b0;
                    o_vector_1 <= concat_bus[31:24];
                    o_vector_2 <= concat_bus[23:16];
                    o_vector_3 <= concat_bus[15:8];
                    o_vector_4 <= concat_bus[7:0];
                end
                READY: begin
                    o_ready <= 1'b1;
                    o_error <= 1'b0;
                    if (i_clear) begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end
                end
                FAULT: begin
                    o_ready    <= 1'b0;
                    o_error    <= 1'b1;
                    o_vector_1 <= 8'd0;
                    o_vector_2 <= 8'd0;
                    o_vector_3 <= 8'd0;
                    o_vector_4 <= 8'd0;
                end
                default: begin
                    o_ready    <= 1'b0;
                    o_error    <= 1'b0;
                    o_vector_1 <= 8'd0;
                    o_vector_2 <= 8'd0;
                    o_vector_3 <= 8'd0;
                    o_vector_4 <= 8'd0;
                end
            endcase
        end
    end

endmodule
