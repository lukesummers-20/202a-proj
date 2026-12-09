module traffic_light (
    input  wire       rst_n,
    input  wire       clk,
    input  wire       pass_request,
    output wire [7:0] clock,
    output reg        red,
    output reg        yellow,
    output reg        green
);

    // State encoding
    localparam [1:0] idle      = 2'd0,
                     s1_red    = 2'd1,
                     s2_yellow = 2'd2,
                     s3_green  = 2'd3;

    reg [7:0] cnt;      // remaining cycles in current state
    reg [1:0] state;    // current state
    reg       p_red;    // next value of red
    reg       p_yellow; // next value of yellow
    reg       p_green;  // next value of green

    assign clock = cnt;

    // ------------------------------------------------------------
    // Block 1: state transition logic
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
    // Block 2: counter logic
    // cnt holds the number of remaining clock cycles in the state.
    // ------------------------------------------------------------
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            cnt <= 8'd10;
        end else begin
            case (state)
                idle: begin
                    cnt <= 8'd10;                       // load red duration
                end
                s1_red: begin
                    if (cnt == 8'd1) cnt <= 8'd60;      // red -> green: 60 cycles
                    else             cnt <= cnt - 8'd1;
                end
                s3_green: begin
                    if (pass_request && (cnt > 8'd10))  // pedestrian request: shorten to 10
                        cnt <= 8'd10;
                    else if (cnt == 8'd1)
                        cnt <= 8'd5;                    // green -> yellow: 5 cycles
                    else
                        cnt <= cnt - 8'd1;
                end
                s2_yellow: begin
                    if (cnt == 8'd1) cnt <= 8'd10;      // yellow -> red: 10 cycles
                    else             cnt <= cnt - 8'd1;
                end
                default: cnt <= 8'd10;
            endcase
        end
    end

    // ------------------------------------------------------------
    // Next-value logic for the lights (derived from state)
    // ------------------------------------------------------------
    always @(*) begin
        p_red    = 1'b0;
        p_yellow = 1'b0;
        p_green  = 1'b0;
        case (state)
            s1_red:    p_red    = 1'b1;
            s2_yellow: p_yellow = 1'b1;
            s3_green:  p_green  = 1'b1;
            default: ;
        endcase
    end

    // ------------------------------------------------------------
    // Block 3: output registers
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
