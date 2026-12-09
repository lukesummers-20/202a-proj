module ethernet_parser (
    input  wire        clk,
    input  wire        rst,
    input  wire        vld,
    input  wire        sof,
    input  wire [31:0] data,
    input  wire        eof,
    output wire        ack,
    output wire [15:0] field,
    output wire        field_vld
);

    localparam [1:0] IDLE        = 2'd0;
    localparam [1:0] EXTRACTING  = 2'd1;
    localparam [1:0] DONE        = 2'd2;
    localparam [1:0] FAIL_FINAL  = 2'd3;

    reg [1:0]  state;
    reg [3:0]  beat_cnt;
    reg [15:0] temp_extracted_field;
    reg [15:0] field_r;
    reg        field_vld_r;

    assign ack       = 1'b1;
    assign field     = field_r;
    assign field_vld = field_vld_r;

    always @(posedge clk) begin
        if (rst) begin
            state                <= IDLE;
            beat_cnt             <= 4'd0;
            temp_extracted_field <= 16'd0;
            field_r              <= 16'd0;
            field_vld_r          <= 1'b0;
        end else begin
            case (state)
                IDLE: begin
                    field_r     <= 16'd0;
                    field_vld_r <= 1'b0;
                    beat_cnt    <= 4'd0;
                    if (vld && sof) begin
                        // The SOF beat is beat 0; next beat is beat 1 (2nd beat)
                        beat_cnt <= 4'd1;
                        state    <= EXTRACTING;
                    end
                end

                EXTRACTING: begin
                    if (vld) begin
                        if (beat_cnt == 4'd1) begin
                            // 2nd beat: capture the two most significant bytes
                            temp_extracted_field <= data[31:16];
                            state                <= DONE;
                        end
                        if (beat_cnt != 4'hF)
                            beat_cnt <= beat_cnt + 4'd1;
                    end
                    if (eof && !(vld && beat_cnt == 4'd1)) begin
                        // Burst ended before the 2nd beat; abandon extraction
                        state <= IDLE;
                    end
                end

                DONE: begin
                    field_r     <= temp_extracted_field;
                    field_vld_r <= 1'b1;
                    if (eof) begin
                        field_vld_r <= 1'b0;
                        state       <= FAIL_FINAL;
                    end
                end

                FAIL_FINAL: begin
                    field_vld_r <= 1'b0;
                    beat_cnt    <= 4'd0;
                    state       <= IDLE;
                end

                default: begin
                    state <= IDLE;
                end
            endcase
        end
    end

endmodule
