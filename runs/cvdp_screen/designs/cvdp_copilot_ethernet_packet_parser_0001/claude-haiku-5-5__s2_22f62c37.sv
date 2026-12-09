module ethernet_parser (
    input  wire        clk,
    input  wire        rst,
    input  wire        vld,
    input  wire        sof,
    input  wire [31:0] data,
    input  wire        eof,
    output wire        ack,
    output reg  [15:0] field,
    output reg         field_vld
);

    localparam [1:0] S_IDLE       = 2'd0;
    localparam [1:0] S_EXTRACTING = 2'd1;
    localparam [1:0] S_DONE       = 2'd2;
    localparam [1:0] S_FAIL_FINAL = 2'd3;

    reg [1:0]  state;
    reg [3:0]  beat_cnt;
    reg [15:0] temp_extracted_field;

    assign ack = 1'b1;

    always @(posedge clk) begin
        if (rst) begin
            state                 <= S_IDLE;
            beat_cnt              <= 4'd0;
            temp_extracted_field  <= 16'd0;
            field                 <= 16'd0;
            field_vld             <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    field_vld <= 1'b0;
                    if (vld && sof) begin
                        // The SOF beat is beat 0; the next beat to see is beat 1
                        beat_cnt <= 4'd1;
                        field    <= 16'd0;
                        state    <= S_EXTRACTING;
                    end
                end

                S_EXTRACTING: begin
                    if (vld) begin
                        if (beat_cnt == 4'd1) begin
                            // 2nd beat of the burst: capture the two MSBs
                            temp_extracted_field <= data[31:16];
                            field                <= data[31:16];
                            field_vld            <= 1'b1;
                            state                <= eof ? S_FAIL_FINAL : S_DONE;
                        end else if (eof) begin
                            state <= S_IDLE;
                        end
                        if (beat_cnt != 4'hF)
                            beat_cnt <= beat_cnt + 4'd1;
                    end else if (eof) begin
                        state <= S_IDLE;
                    end
                end

                S_DONE: begin
                    field     <= temp_extracted_field;
                    field_vld <= 1'b1;
                    if (eof)
                        state <= S_FAIL_FINAL;
                end

                S_FAIL_FINAL: begin
                    field_vld <= 1'b0;
                    state     <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
