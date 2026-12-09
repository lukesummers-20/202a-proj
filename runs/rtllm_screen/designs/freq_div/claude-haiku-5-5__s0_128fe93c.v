module freq_div (
    input  wire CLK_in,
    input  wire RST,
    output reg  CLK_50,
    output reg  CLK_10,
    output reg  CLK_1
);

    reg [2:0] cnt_10;   // counts 0..4 for divide-by-10
    reg [5:0] cnt_100;  // counts 0..49 for divide-by-100

    // 50 MHz: toggle every input clock edge (divide by 2)
    always @(posedge CLK_in or posedge RST) begin
        if (RST)
            CLK_50 <= 1'b0;
        else
            CLK_50 <= ~CLK_50;
    end

    // 10 MHz: toggle every 5 input clock cycles (divide by 10)
    always @(posedge CLK_in or posedge RST) begin
        if (RST) begin
            CLK_10  <= 1'b0;
            cnt_10  <= 3'd0;
        end
        else if (cnt_10 == 3'd4) begin
            CLK_10  <= ~CLK_10;
            cnt_10  <= 3'd0;
        end
        else begin
            cnt_10  <= cnt_10 + 3'd1;
        end
    end

    // 1 MHz: toggle every 50 input clock cycles (divide by 100)
    always @(posedge CLK_in or posedge RST) begin
        if (RST) begin
            CLK_1    <= 1'b0;
            cnt_100  <= 6'd0;
        end
        else if (cnt_100 == 6'd49) begin
            CLK_1    <= ~CLK_1;
            cnt_100  <= 6'd0;
        end
        else begin
            cnt_100  <= cnt_100 + 6'd1;
        end
    end

endmodule
