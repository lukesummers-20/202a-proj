module traffic_light (
    input  wire       rst_n,        // Active-low reset
    input  wire       clk,          // Clock
    input  wire       pass_request, // Pedestrian request
    output wire [7:0] clock,        // Internal counter value
    output reg        red,
    output reg        yellow,
    output reg        green
);

    // State encoding
    parameter idle      = 2'd0;
    parameter s1_red    = 2'd1;
    parameter s2_yellow = 2'd2;
    parameter s3_green  = 2'd3;

    // Durations (clock cycles)
    localparam [7:0] RED_TIME    = 8'd10;
    localparam [7:0] GREEN_TIME  = 8'd60;
    localparam [7:0] YELLOW_TIME = 8'd5;
    localparam [7:0] PED_TIME    = 8'd10;

    reg [7:0] cnt;
    reg [1:0] state;
    reg       p_red, p_yellow, p_green;

    assign clock = cnt;

    // ------------------------------------------------------------
    // State transition logic
    // ------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= idle;
        end else begin
            case (state)
                idle:      state <= s1_red;
                s1_red:    if (cnt == 8'd1) state <= s3_green;
                s3_green:  if (cnt == 8'd1) state <= s2_yellow;
                s2_yellow: if (cnt == 8'd1) state <= s1_red;
                default:   state <= idle;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Counter logic
    // ------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= RED_TIME;
        end else begin
            case (state)
                idle: begin
                    cnt <= RED_TIME;
                end
                s1_red: begin
                    if (cnt == 8'd1)
                        cnt <= GREEN_TIME;
                    else
                        cnt <= cnt - 8'd1;
                end
                s3_green: begin
                    if (cnt == 8'd1)
                        cnt <= YELLOW_TIME;
                    else if (pass_request && (cnt > PED_TIME))
                        cnt <= PED_TIME;   // Shorten remaining green to 10
                    else
                        cnt <= cnt - 8'd1;
                end
                s2_yellow: begin
                    if (cnt == 8'd1)
                        cnt <= RED_TIME;
                    else
                        cnt <= cnt - 8'd1;
                end
                default: cnt <= RED_TIME;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Next-value (decode) logic for the lights
    // ------------------------------------------------------------
    always @(*) begin
        p_red    = (state == s1_red);
        p_yellow = (state == s2_yellow);
        p_green  = (state == s3_green);
    end

    // ------------------------------------------------------------
    // Output registers
    // ------------------------------------------------------------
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
