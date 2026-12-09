module multi_booth_8bit (
    input              clk,
    input              reset,
    input      [7:0]   a,
    input      [7:0]   b,
    output reg [15:0]  p,
    output reg         rdy
);

    // Sign-extended operand registers
    reg [15:0] multiplier;     // holds sign-extended a (Booth-encoded bits)
    reg [15:0] multiplicand;   // holds sign-extended b, shifted left each step
    reg [4:0]  ctr;            // step counter (0..16)

    wire cur_bit  = multiplier[ctr[3:0]];
    wire prev_bit = (ctr == 5'd0) ? 1'b0 : multiplier[ctr[3:0] - 4'd1];

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            multiplier   <= {{8{a[7]}}, a};
            multiplicand <= {{8{b[7]}}, b};
            p            <= 16'd0;
            ctr          <= 5'd0;
            rdy          <= 1'b0;
        end
        else if (ctr < 5'd16) begin
            // Booth radix-2 decision on bit pair (multiplier[i], multiplier[i-1])
            if (cur_bit == 1'b0 && prev_bit == 1'b1)
                p <= p + multiplicand;          // 01 -> add
            else if (cur_bit == 1'b1 && prev_bit == 1'b0)
                p <= p - multiplicand;          // 10 -> subtract

            multiplicand <= multiplicand << 1;  // shift for next partial product
            ctr          <= ctr + 5'd1;

            if (ctr == 5'd15)
                rdy <= 1'b1;                    // completion after 16 steps
        end
    end

endmodule
