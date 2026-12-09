module traffic_light (
    input  wire       rst_n,        // Active-low asynchronous reset
    input  wire       clk,          // System clock
    input  wire       pass_request, // Pedestrian request (shortens green to 10 clocks)
    output wire [7:0] clock,        // Internal counter value
    output reg        red,
    output reg        yellow,
    output reg        green
);

    // State encoding
    localparam [1:0] idle     = 2'd0,
                     s1_red   = 2'd1,
                     s2_yellow = 2'd2,
                     s3_green = 2'd3;

    // Durations (in clock cycles)
    localparam [7:0] GREEN_TIME  = 8'd60,
                     YELLOW_TIME = 8'd5,
                     RED_TIME    = 8'd10,
                     PED_GREEN   = 8'd10;

    reg [7:0] cnt;
    reg [1:0] state;
    reg       p_red, p_yellow, p_green;

    assign clock = cnt;

    // ------------------------------------------------------------------
    // Block 1: state transition logic
    // ------------------------------------------------------------------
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

    // ------------------------------------------------------------------
    // Block 2: counter logic
    // ------------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= RED_TIME;
        end else begin
            case (state)
                idle: cnt <= RED_TIME;

                s1_red: begin
                    if (cnt == 8'd1) cnt <= GREEN_TIME;
                    else             cnt <= cnt - 8'd1;
                end

                s3_green: begin
                    if (cnt == 8'd1)
                        cnt <= YELLOW_TIME;
                    else if (pass_request && (cnt > PED_GREEN))
                        cnt <= PED_GREEN;          // shorten remaining green to 10
                    else
                        cnt <= cnt - 8'd1;
                end

                s2_yellow: begin
                    if (cnt == 8'd1) cnt <= RED_TIME;
                    else             cnt <= cnt - 8'd1;
                end

                default: cnt <= RED_TIME;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // Next-value logic for the lamp signals (derived from state)
    // ------------------------------------------------------------------
    always @(*) begin
        p_red    = 1'b0;
        p_yellow = 1'b0;
        p_green  = 1'b0;
        case (state)
            s1_red:    p_red    = 1'b1;
            s2_yellow: p_yellow = 1'b1;
            s3_green:  p_green  = 1'b1;
            default:   ;  // idle: all lamps off
        endcase
    end

    // ------------------------------------------------------------------
    // Block 3: output registers
    // ------------------------------------------------------------------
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
