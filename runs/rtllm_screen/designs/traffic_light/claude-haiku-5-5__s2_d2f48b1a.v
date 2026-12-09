module traffic_light (
    input  wire       rst_n,        // Active-low reset
    input  wire       clk,          // Clock
    input  wire       pass_request, // Pedestrian request
    output wire [7:0] clock,        // Internal counter value
    output reg        red,
    output reg        yellow,
    output reg        green
);

    // State encodings
    parameter idle      = 2'd0;
    parameter s1_red    = 2'd1;
    parameter s2_yellow = 2'd2;
    parameter s3_green  = 2'd3;

    // Durations (counter counts down to 0; a state lasts D cycles, loaded as D-1)
    localparam RED_LOAD    = 8'd9;   // 10 cycles
    localparam GREEN_LOAD  = 8'd59;  // 60 cycles
    localparam YELLOW_LOAD = 8'd4;   // 5 cycles
    localparam PED_LOAD    = 8'd9;   // shortened green: 10 cycles remaining

    reg [1:0] state;
    reg [7:0] cnt;
    reg       p_red, p_yellow, p_green;

    assign clock = cnt;

    // State transition logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= idle;
        end else begin
            case (state)
                idle:      state <= s1_red;
                s1_red:    if (cnt == 8'd0) state <= s3_green;
                s3_green:  if (cnt == 8'd0) state <= s2_yellow;
                s2_yellow: if (cnt == 8'd0) state <= s1_red;
                default:   state <= idle;
            endcase
        end
    end

    // Counter logic
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 8'd0;
        end else if (state == idle) begin
            cnt <= RED_LOAD;
        end else if (cnt == 8'd0) begin
            case (state)
                s1_red:    cnt <= GREEN_LOAD;
                s3_green:  cnt <= YELLOW_LOAD;
                s2_yellow: cnt <= RED_LOAD;
                default:   cnt <= 8'd0;
            endcase
        end else if (pass_request && state == s3_green && cnt > PED_LOAD) begin
            // Remaining green > 10 clocks: shorten to 10 clocks
            cnt <= PED_LOAD;
        end else begin
            cnt <= cnt - 8'd1;
        end
    end

    // Next-value light signals (derived from state)
    always @(*) begin
        p_red    = (state == s1_red);
        p_yellow = (state == s2_yellow);
        p_green  = (state == s3_green);
    end

    // Output light registers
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
