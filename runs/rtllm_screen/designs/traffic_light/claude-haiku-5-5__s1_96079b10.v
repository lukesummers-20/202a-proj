module traffic_light (
    input  wire       rst_n,        // Active-low asynchronous reset
    input  wire       clk,          // Clock
    input  wire       pass_request, // Pedestrian request
    output wire [7:0] clock,        // Internal counter value
    output reg        red,
    output reg        yellow,
    output reg        green
);

    // State encoding
    parameter idle     = 2'b00;
    parameter s1_red   = 2'b01;
    parameter s2_yellow = 2'b10;
    parameter s3_green = 2'b11;

    reg [7:0] cnt;      // Remaining cycles in current state
    reg [1:0] state;
    reg       p_red, p_yellow, p_green;

    assign clock = cnt;

    // Combinational next-output decode from current state
    always @(*) begin
        p_red    = (state == s1_red);
        p_yellow = (state == s2_yellow);
        p_green  = (state == s3_green);
    end

    // State transition logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= idle;
        end else begin
            case (state)
                idle:       state <= s1_red;
                s1_red:     if (cnt == 8'd1) state <= s3_green;
                s3_green:   if (cnt == 8'd1) state <= s2_yellow;
                s2_yellow:  if (cnt == 8'd1) state <= s1_red;
                default:    state <= idle;
            endcase
        end
    end

    // Counter logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 8'd10;
        end else begin
            case (state)
                idle: cnt <= 8'd10;
                s1_red: begin
                    if (cnt == 8'd1) cnt <= 8'd60;   // next: green
                    else             cnt <= cnt - 8'd1;
                end
                s3_green: begin
                    if (pass_request && (cnt > 8'd10)) cnt <= 8'd10; // shorten green
                    else if (cnt == 8'd1)              cnt <= 8'd5;  // next: yellow
                    else                               cnt <= cnt - 8'd1;
                end
                s2_yellow: begin
                    if (cnt == 8'd1) cnt <= 8'd10;   // next: red
                    else             cnt <= cnt - 8'd1;
                end
                default: cnt <= 8'd10;
            endcase
        end
    end

    // Output registers
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            red    <= 1'b0;
            yellow <= 1'b0;
            green  <= 1'b0;
        end else begin
            red    <= p_red;
            yellow <= p_yellow;
            green  <= p_green;
        end
    end

endmodule
