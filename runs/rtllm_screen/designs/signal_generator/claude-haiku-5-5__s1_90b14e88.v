module signal_generator (
    input        clk,
    input        rst_n,
    output reg [4:0] wave
);

    // state = 0: counting up, state = 1: counting down
    reg state;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= 1'b0;
            wave  <= 5'd0;
        end else begin
            case (state)
                1'b0: begin
                    if (wave == 5'd31) begin
                        // Hold at peak for one extra cycle, then reverse
                        state <= 1'b1;
                        wave  <= 5'd31;
                    end else begin
                        wave  <= wave + 5'd1;
                    end
                end

                1'b1: begin
                    if (wave == 5'd0) begin
                        // Hold at trough for one extra cycle, then reverse
                        state <= 1'b0;
                        wave  <= 5'd0;
                    end else begin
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
