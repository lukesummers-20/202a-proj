module multi_16bit (
    input             clk,
    input             rst_n,
    input             start,
    input      [15:0] ain,
    input      [15:0] bin,
    output     [31:0] yout,
    output            done
);

    // Shift count register
    reg  [4:0]  i;
    // Multiplicand, multiplier and product registers
    reg  [15:0] areg;
    reg  [15:0] breg;
    reg  [31:0] yout_r;
    // Completion flag
    reg         done_r;

    // Shift count control
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            i <= 5'd0;
        else if (start) begin
            if (i < 5'd17)
                i <= i + 5'd1;
        end
        else
            i <= 5'd0;
    end

    // Multiplication completion flag
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            done_r <= 1'b0;
        else if (i == 5'd16)
            done_r <= 1'b1;
        else if (i == 5'd17)
            done_r <= 1'b0;
    end

    // Shift and accumulate operation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            areg   <= 16'd0;
            breg   <= 16'd0;
            yout_r <= 32'd0;
        end
        else if (start) begin
            if (i == 5'd0) begin
                // Latch operands and clear the product accumulator
                areg   <= ain;
                breg   <= bin;
                yout_r <= 32'd0;
            end
            else if (i < 5'd17) begin
                // Accumulate shifted multiplier when multiplicand bit (i-1) is set
                if (areg[i-1])
                    yout_r <= yout_r + ({16'd0, breg} << (i - 5'd1));
            end
        end
    end

    assign yout = yout_r;
    assign done = done_r;

endmodule
