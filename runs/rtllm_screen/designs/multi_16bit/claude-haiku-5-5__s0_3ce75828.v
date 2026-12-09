module multi_16bit (
    input             clk,
    input             rst_n,
    input             start,
    input      [15:0] ain,
    input      [15:0] bin,
    output     [31:0] yout,
    output            done
);

    reg [5:0]  i;        // shift count register
    reg [15:0] areg;     // multiplicand register
    reg [15:0] breg;     // multiplier register
    reg [31:0] yout_r;   // product register
    reg        done_r;   // completion flag

    // Shift count control
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            i <= 6'd0;
        end else if (start) begin
            if (i < 6'd17)
                i <= i + 6'd1;
        end else begin
            i <= 6'd0;
        end
    end

    // Multiplication completion flag
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            done_r <= 1'b0;
        end else if (i == 6'd16) begin
            done_r <= 1'b1;
        end else if (i == 6'd17) begin
            done_r <= 1'b0;
        end
    end

    // Shift and accumulate operation
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            areg   <= 16'd0;
            breg   <= 16'd0;
            yout_r <= 32'd0;
        end else if (start) begin
            if (i == 6'd0) begin
                areg   <= ain;
                breg   <= bin;
                yout_r <= 32'd0;
            end else if (i < 6'd17) begin
                if (areg[i-1])
                    yout_r <= yout_r + ({16'd0, breg} << (i - 1));
            end
        end
    end

    assign yout = yout_r;
    assign done = done_r;

endmodule
