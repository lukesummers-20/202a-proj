module accu (
    input              clk,
    input              rst_n,
    input      [7:0]   data_in,
    input              valid_in,
    output reg         valid_out,
    output reg [9:0]   data_out
);

    reg [1:0] cnt;     // counts valid inputs within the current group of 4
    reg [9:0] acc;     // running accumulation of the current group

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt       <= 2'd0;
            acc       <= 10'd0;
            data_out  <= 10'd0;
            valid_out <= 1'b0;
        end else begin
            valid_out <= 1'b0;   // default: valid_out is a one-cycle pulse

            if (valid_in) begin
                if (cnt == 2'd3) begin
                    // 4th input: output the total of the four inputs
                    data_out  <= acc + data_in;
                    valid_out <= 1'b1;
                    acc       <= 10'd0;
                    cnt       <= 2'd0;
                end else begin
                    acc <= acc + data_in;
                    cnt <= cnt + 2'd1;
                end
            end
        end
    end

endmodule
