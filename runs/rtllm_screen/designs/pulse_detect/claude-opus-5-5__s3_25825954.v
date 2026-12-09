module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam S_IDLE = 2'd0;  // initial state, no useful history
    localparam S_0    = 2'd1;  // last sample was 0
    localparam S_01   = 2'd2;  // last two samples were 0,1
    localparam S_010  = 2'd3;  // last three samples were 0,1,0 (pulse end)

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    data_out <= 1'b0;
                    if (data_in) state <= S_IDLE;
                    else         state <= S_0;
                end
                S_0: begin
                    data_out <= 1'b0;
                    if (data_in) state <= S_01;
                    else         state <= S_0;
                end
                S_01: begin
                    if (data_in) begin
                        state    <= S_IDLE;
                        data_out <= 1'b0;
                    end else begin
                        state    <= S_010;
                        data_out <= 1'b1;   // end cycle of a pulse
                    end
                end
                S_010: begin
                    // Last sample was 0, can be the start of a new pulse
                    data_out <= 1'b0;
                    if (data_in) state <= S_01;
                    else         state <= S_0;
                end
                default: begin
                    state    <= S_IDLE;
                    data_out <= 1'b0;
                end
            endcase
        end
    end

endmodule
