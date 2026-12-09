module signal_generator (
    input  wire       clk,
    input  wire       rst_n,
    output reg  [4:0] wave
);

    // State register: 0 = counting up, 1 = counting down
    reg state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= 1'b0;
            wave  <= 5'd0;
        end else begin
            case (state)
                1'b0: begin
                    // Incrementing phase
                    if (wave == 5'd31) begin
                        // Hold at 31 for one extra cycle, then change direction
                        state <= 1'b1;
                        wave  <= 5'd31;
                    end else begin
                        wave <= wave + 5'd1;
                    end
                end

                1'b1: begin
                    // Decrementing phase
                    if (wave == 5'd0) begin
                        // Hold at 0 for one extra cycle, then change direction
                        state <= 1'b0;
                        wave  <= 5'd0;
                    end else begin
                        wave <= wave - 5'd1;
                    end
                end

                default: begin
                    state <= 1'b0;
                    wave  <= 5'd0;
                end
            endcase
        end
    end

endmodule
