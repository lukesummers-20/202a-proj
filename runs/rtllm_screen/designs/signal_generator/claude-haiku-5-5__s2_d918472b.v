module signal_generator (
    input  wire       clk,
    input  wire       rst_n,
    output reg  [4:0] wave
);

    // State encoding
    localparam S_UP   = 1'b0; // counting up
    localparam S_DOWN = 1'b1; // counting down

    reg state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= S_UP;
            wave  <= 5'd0;
        end else begin
            case (state)
                S_UP: begin
                    if (wave == 5'd31) begin
                        // Hold at 31 for one extra cycle, then change direction
                        state <= S_DOWN;
                        wave  <= 5'd31;
                    end else begin
                        wave <= wave + 5'd1;
                    end
                end

                S_DOWN: begin
                    if (wave == 5'd0) begin
                        // Hold at 0 for one extra cycle, then change direction
                        state <= S_UP;
                        wave  <= 5'd0;
                    end else begin
                        wave <= wave - 5'd1;
                    end
                end

                default: begin
                    state <= S_UP;
                    wave  <= 5'd0;
                end
            endcase
        end
    end

endmodule
