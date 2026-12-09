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
    output wire [1:0] o_fsm_status,
    output reg [7:0]  o_vector_1,
    output reg [7:0]  o_vector_2,
    output reg [7:0]  o_vector_3,
    output reg [7:0]  o_vector_4
);

    localparam [1:0] S_IDLE    = 2'b00;
    localparam [1:0] S_PROCESS = 2'b01;
    localparam [1:0] S_READY   = 2'b10;
    localparam [1:0] S_FAULT   = 2'b11;

    reg [1:0] r_state;

    assign o_fsm_status = r_state;

    wire [29:0] w_concat = {i_vector_1, i_vector_2, i_vector_3,
                            i_vector_4, i_vector_5, i_vector_6};
    wire [31:0] w_bus    = {w_concat, 2'b11};

    always @(posedge i_clk) begin
        if (!i_rst_n) begin
            r_state   <= S_IDLE;
            o_ready   <= 1'b0;
            o_error   <= 1'b0;
            o_vector_1 <= 8'd0;
            o_vector_2 <= 8'd0;
            o_vector_3 <= 8'd0;
            o_vector_4 <= 8'd0;
        end
        else if (i_fault) begin
            // Fault takes precedence over all other inputs
            r_state    <= S_FAULT;
            o_ready    <= 1'b0;
            o_error    <= 1'b1;
            o_vector_1 <= 8'd0;
            o_vector_2 <= 8'd0;
            o_vector_3 <= 8'd0;
            o_vector_4 <= 8'd0;
        end
        else begin
            case (r_state)
                S_IDLE: begin
                    o_ready <= 1'b0;
                    o_error <= 1'b0;
                    if (i_clear) begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end
                    if (i_enable)
                        r_state <= S_PROCESS;
                end

                S_PROCESS: begin
                    o_error    <= 1'b0;
                    o_vector_1 <= w_bus[31:24];
                    o_vector_2 <= w_bus[23:16];
                    o_vector_3 <= w_bus[15:8];
                    o_vector_4 <= w_bus[7:0];
                    o_ready    <= 1'b0;
                    r_state    <= S_READY;
                end

                S_READY: begin
                    o_error <= 1'b0;
                    if (i_clear) begin
                        o_vector_1 <= 8'd0;
                        o_vector_2 <= 8'd0;
                        o_vector_3 <= 8'd0;
                        o_vector_4 <= 8'd0;
                    end
                    if (i_ack) begin
                        o_ready <= 1'b0;
                        r_state <= S_IDLE;
                    end
                    else begin
                        o_ready <= 1'b1;
                    end
                end

                S_FAULT: begin
                    o_ready    <= 1'b0;
                    o_error    <= 1'b1;
                    o_vector_1 <= 8'd0;
                    o_vector_2 <= 8'd0;
                    o_vector_3 <= 8'd0;
                    o_vector_4 <= 8'd0;
                    if (i_clear) begin
                        o_error <= 1'b0;
                        r_state <= S_IDLE;
                    end
                end

                default: begin
                    r_state <= S_IDLE;
                    o_ready <= 1'b0;
                    o_error <= 1'b0;
                end
            endcase
        end
    end

endmodule
