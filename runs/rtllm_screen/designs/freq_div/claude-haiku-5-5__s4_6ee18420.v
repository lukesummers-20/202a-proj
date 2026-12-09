module freq_div (
    input  wire CLK_in,   // 100 MHz input clock
    input  wire RST,      // Active-high reset
    output reg  CLK_50,   // CLK_in / 2  -> 50 MHz
    output reg  CLK_10,   // CLK_in / 10 -> 10 MHz
    output reg  CLK_1     // CLK_in / 100 -> 1 MHz
);

    reg [2:0] cnt_10;  // counts 0..4 for divide-by-10
    reg [5:0] cnt_100; // counts 0..49 for divide-by-100

    // CLK_50 generation: toggle every input clock edge
    always @(posedge CLK_in or posedge RST) begin
        if (RST)
            CLK_50 <= 1'b0;
        else
            CLK_50 <= ~CLK_50;
    end

    // CLK_10 generation
    always @(posedge CLK_in or posedge RST) begin
        if (RST) begin
            CLK_10 <= 1'b0;
            cnt_10 <= 3'd0;
        end
        else if (cnt_10 == 3'd4) begin
            CLK_10 <= ~CLK_10;
            cnt_10 <= 3'd0;
        end
        else begin
            cnt_10 <= cnt_10 + 3'd1;
        end
    end

    // CLK_1 generation
    always @(posedge CLK_in or posedge RST) begin
        if (RST) begin
            CLK_1  <= 1'b0;
            cnt_100 <= 6'd0;
        end
        else if (cnt_100 == 6'd49) begin
            CLK_1  <= ~CLK_1;
            cnt_100 <= 6'd0;
        end
        else begin
            cnt_100 <= cnt_100 + 6'd1;
        end
    end

endmodule
