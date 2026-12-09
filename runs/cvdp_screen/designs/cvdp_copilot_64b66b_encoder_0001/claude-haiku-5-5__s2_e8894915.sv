module encoder_64b66b (
    input  logic         clk_in,
    input  logic         rst_in,
    input  logic [63:0]  encoder_data_in,
    input  logic [7:0]   encoder_control_in,
    output logic [65:0]  encoder_data_out
);

    logic [1:0]  sync_word;
    logic [63:0] payload;

    always_comb begin
        if (encoder_control_in == 8'b0000_0000) begin
            sync_word = 2'b01;
            payload   = encoder_data_in;
        end else begin
            sync_word = 2'b10;
            payload   = 64'd0;
        end
    end

    always_ff @(posedge clk_in or posedge rst_in) begin
        if (rst_in) begin
            encoder_data_out <= 66'd0;
        end else begin
            encoder_data_out <= {sync_word, payload};
        end
    end

endmodule
