module vga_controller (
    input  logic        clock,      // 25 MHz pixel clock
    input  logic        reset,      // Active-high asynchronous reset
    input  logic [7:0]  color_in,   // RRRGGGBB pixel color
    output logic        hsync,      // Horizontal sync (active-low pulse per VGA protocol)
    output logic        vsync,      // Vertical sync (active-low pulse per VGA protocol)
    output logic [7:0]  red,
    output logic [7:0]  green,
    output logic [7:0]  blue,
    output logic [9:0]  next_x,     // Current pixel X within active area
    output logic [9:0]  next_y,     // Current pixel Y within active area
    output logic        sync,       // Held constant at 0
    output logic        clk,        // VGA clock (directly connected to clock)
    output logic        blank,      // High during blanking intervals
    output logic        line_done   // Pulses high when a horizontal line completes
);

    // Horizontal timing (pixels)
    localparam int H_ACTIVE = 640;
    localparam int H_FRONT  = 16;
    localparam int H_PULSE  = 96;
    localparam int H_BACK   = 48;

    // Vertical timing (lines)
    localparam int V_ACTIVE = 480;
    localparam int V_FRONT  = 10;
    localparam int V_PULSE  = 2;
    localparam int V_BACK   = 33;

    typedef enum logic [1:0] {
        S_ACTIVE = 2'd0,
        S_FRONT  = 2'd1,
        S_PULSE  = 2'd2,
        S_BACK   = 2'd3
    } state_t;

    state_t      h_state;
    state_t      v_state;
    logic [9:0]  h_counter;
    logic [9:0]  v_counter;

    // End of a horizontal line (last pixel of back porch)
    wire line_end = (h_state == S_BACK) && (h_counter == 10'(H_BACK - 1));

    // Active display region
    wire active = (h_state == S_ACTIVE) && (v_state == S_ACTIVE);

    assign clk   = clock;
    assign sync  = 1'b0;
    assign blank = ~active;

    always_ff @(posedge clock or posedge reset) begin
        if (reset) begin
            h_state   <= S_ACTIVE;
            v_state   <= S_ACTIVE;
            h_counter <= 10'd0;
            v_counter <= 10'd0;
            line_done <= 1'b0;
            hsync     <= 1'b1;
            vsync     <= 1'b1;
            red       <= 8'd0;
            green     <= 8'd0;
            blue      <= 8'd0;
            next_x    <= 10'd0;
            next_y    <= 10'd0;
        end else begin
            // line_done pulses for one clock at end of each line
            line_done <= line_end;

            // ---------------- Horizontal FSM ----------------
            case (h_state)
                S_ACTIVE: begin
                    if (h_counter == 10'(H_ACTIVE - 1)) begin
                        h_state   <= S_FRONT;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                S_FRONT: begin
                    if (h_counter == 10'(H_FRONT - 1)) begin
                        h_state   <= S_PULSE;
                        h_counter <= 10'd0;
                        hsync     <= 1'b0;          // start of sync pulse
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                S_PULSE: begin
                    if (h_counter == 10'(H_PULSE - 1)) begin
                        h_state   <= S_BACK;
                        h_counter <= 10'd0;
                        hsync     <= 1'b1;          // end of sync pulse
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                S_BACK: begin
                    if (h_counter == 10'(H_BACK - 1)) begin
                        h_state   <= S_ACTIVE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                default: begin
                    h_state   <= S_ACTIVE;
                    h_counter <= 10'd0;
                end
            endcase

            // ---------------- Vertical FSM ----------------
            // Advances only when the horizontal machine completes a line
            if (line_end) begin
                case (v_state)
                    S_ACTIVE: begin
                        if (v_counter == 10'(V_ACTIVE - 1)) begin
                            v_state   <= S_FRONT;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    S_FRONT: begin
                        if (v_counter == 10'(V_FRONT - 1)) begin
                            v_state   <= S_PULSE;
                            v_counter <= 10'd0;
                            vsync     <= 1'b0;      // start of vsync pulse
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    S_PULSE: begin
                        if (v_counter == 10'(V_PULSE - 1)) begin
                            v_state   <= S_BACK;
                            v_counter <= 10'd0;
                            vsync     <= 1'b1;      // end of vsync pulse
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    S_BACK: begin
                        if (v_counter == 10'(V_BACK - 1)) begin
                            v_state   <= S_ACTIVE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    default: begin
                        v_state   <= S_ACTIVE;
                        v_counter <= 10'd0;
                    end
                endcase
            end

            // ---------------- Pixel position tracking ----------------
            next_x <= (h_state == S_ACTIVE) ? h_counter : 10'd0;
            next_y <= (v_state == S_ACTIVE) ? v_counter : 10'd0;

            // ---------------- Color output ----------------
            if (active) begin
                red   <= {color_in[7:5], 5'd0};
                green <= {color_in[4:2], 5'd0};
                blue  <= {color_in[1:0], 6'd0};
            end else begin
                red   <= 8'd0;
                green <= 8'd0;
                blue  <= 8'd0;
            end
        end
    end

endmodule
