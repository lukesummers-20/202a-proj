module pulse_detect (
    input  wire clk,
    input  wire rst_n,
    input  wire data_in,
    output reg  data_out
);

    // State encoding
    localparam S_IDLE = 2'b00;  // nothing useful seen yet
    localparam S_0    = 2'b01;  // seen a '0'
    localparam S_01   = 2'b10;  // seen "0" then "1"

    reg [1:0] state;

    always @(posedge clk or negedge rst_n) begin
        if (~rst_n) begin
            state    <= S_IDLE;
            data_out <= 1'b0;
        end
        else begin
            case (state)
                S_IDLE: begin
                    if (data_in == 1'b0)
                        state <= S_0;
                    else
                        state <= S_IDLE;
                    data_out <= 1'b0;
                end

                S_0: begin
                    if (data_in == 1'b1)
                        state <= S_01;
                    else
                        state <= S_0;
                    data_out <= 1'b0;
                end

                S_01: begin
                    if (data_in == 1'b0) begin
                        // "010" completed: pulse end; the trailing 0 can
                        // start the next pulse
                        state    <= S_0;
                        data_out <= 1'b1;
                    end
                    else begin
                        state    <= S_IDLE;
                        data_out <= 1'b0;
                    end
                end

                default: begin
                    state    <= S_IDLE;
                    data_out <= 1'b0;
                end
            endcase
        end
    end

endmodule
