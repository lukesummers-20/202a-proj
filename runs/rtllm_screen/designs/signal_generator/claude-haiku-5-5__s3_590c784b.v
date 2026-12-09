module signal_generator (
    input  wire       clk,
    input  wire       rst_n,
    output reg  [4:0] wave
);

    reg state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= 1'b0;
            wave  <= 5'd0;
        end
        else begin
            case (state)
                1'b0: begin
                    // Counting up
                    if (wave == 5'd31) begin
                        state <= 1'b1;   // Change direction
                        wave  <= wave;   // Hold 31 for one extra cycle
                    end
                    else begin
                        wave  <= wave + 5'd1;
                    end
                end

                1'b1: begin
                    // Counting down
                    if (wave == 5'd0) begin
                        state <= 1'b0;   // Change direction
                        wave  <= wave;   // Hold 0 for one extra cycle
                    end
                    else begin
                        wave  <= wave - 5'd1;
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
