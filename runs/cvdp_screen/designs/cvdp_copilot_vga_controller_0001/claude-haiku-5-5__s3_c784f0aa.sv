module vga_controller (
    input  logic       clock,
    input  logic       reset,
    input  logic [7:0] color_in,
    output logic       hsync,
    output logic       vsync,
    output logic [7:0] red,
    output logic [7:0] green,
    output logic [7:0] blue,
    output logic [9:0] next_x,
    output logic [9:0] next_y,
    output logic       sync,
    output logic       clk,
    output logic       blank,
    output logic       line_done
);

    // Horizontal timing (pixel clocks)
    localparam int H_ACTIVE = 640;
    localparam int H_FRONT  = 16;
    localparam int H_PULSE  = 96;
    localparam int H_BACK   = 48;

    // Vertical timing (lines)
    localparam int V_ACTIVE = 480;
    localparam int V_FRONT  = 10;
    localparam int V_PULSE  = 2;
    localparam int V_BACK   = 33;

    typedef enum logic [1:0] {S_ACTIVE, S_FRONT, S_PULSE, S_BACK} state_t;

    state_t          h_state;
    state_t          v_state;
    logic [9:0]      h_counter;
    logic [9:0]      v_counter;

    assign clk  = clock;
    assign sync = 1'b0;

    always_ff @(posedge clock or posedge reset) begin
        if (reset) begin
            h_state   <= S_ACTIVE;
            v_state   <= S_ACTIVE;
            h_counter <= '0;
            v_counter <= '0;
            line_done <= 1'b0;
            hsync     <= 1'b1;
            vsync     <= 1'b1;
            red       <= 8'd0;
            green     <= 8'd0;
            blue      <= 8'd0;
            next_x    <= '0;
            next_y    <= '0;
            blank     <= 1'b0;
        end else begin
            // Line completion flag: high during the last back-porch cycle of each line
            line_done <= (h_state == S_BACK) && (h_counter == H_BACK - 1);

            // Horizontal state machine
            case (h_state)
                S_ACTIVE: begin
                    if (h_counter == H_ACTIVE - 1) begin
                        h_state   <= S_FRONT;
                        h_counter <= '0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_FRONT: begin
                    if (h_counter == H_FRONT - 1) begin
                        h_state   <= S_PULSE;
                        h_counter <= '0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_PULSE: begin
                    if (h_counter == H_PULSE - 1) begin
                        h_state   <= S_BACK;
                        h_counter <= '0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_BACK: begin
                    if (h_counter == H_BACK - 1) begin
                        h_state   <= S_ACTIVE;
                        h_counter <= '0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                default: begin
                    h_state   <= S_ACTIVE;
                    h_counter <= '0;
                end
            endcase

            // Vertical state machine: advances once per completed horizontal line
            if ((h_state == S_BACK) && (h_counter == H_BACK - 1)) begin
                case (v_state)
                    S_ACTIVE: begin
                        if (v_counter == V_ACTIVE - 1) begin
                            v_state   <= S_FRONT;
                            v_counter <= '0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_FRONT: begin
                        if (v_counter == V_FRONT - 1) begin
                            v_state   <= S_PULSE;
                            v_counter <= '0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_PULSE: begin
                        if (v_counter == V_PULSE - 1) begin
                            v_state   <= S_BACK;
                            v_counter <= '0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_BACK: begin
                        if (v_counter == V_BACK - 1) begin
                            v_state   <= S_ACTIVE;
                            v_counter <= '0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    default: begin
                        v_state   <= S_ACTIVE;
                        v_counter <= '0;
                    end
                endcase
            end

            // Sync signals (active-low pulse per VGA timing steps 6 and 11)
            hsync <= (h_state != S_PULSE);
            vsync <= (v_state != S_PULSE);

            // Pixel position tracking
            next_x <= (h_state == S_ACTIVE) ? h_counter : 10'd0;
            next_y <= (v_state == S_ACTIVE) ? v_counter : 10'd0;

            // Color output and blanking
            if ((h_state == S_ACTIVE) && (v_state == S_ACTIVE)) begin
                red   <= {color_in[7:5], 5'd0};
                green <= {color_in[4:2], 5'd0};
                blue  <= {color_in[1:0], 6'd0};
                blank <= 1'b0;
            end else begin
                red   <= 8'd0;
                green <= 8'd0;
                blue  <= 8'd0;
                blank <= 1'b1;
            end
        end
    end

endmodule
