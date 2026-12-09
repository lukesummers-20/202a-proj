module vga_controller (
    input  logic       clock,      // 25 MHz VGA pixel clock
    input  logic       reset,      // Active-high asynchronous reset
    input  logic [7:0] color_in,   // RRRGGGBB pixel color
    output logic       hsync,      // Horizontal sync (HIGH except during pulse)
    output logic       vsync,      // Vertical sync (HIGH except during pulse)
    output logic [7:0] red,
    output logic [7:0] green,
    output logic [7:0] blue,
    output logic [9:0] next_x,     // Current active pixel X coordinate
    output logic [9:0] next_y,     // Current active pixel Y coordinate
    output logic       sync,       // Fixed low
    output logic       clk,        // VGA clock, directly connected to clock
    output logic       blank,      // High during blanking intervals
    output logic       line_done   // Pulses high at end of each horizontal line
);

    // Horizontal timing (pixels)
    localparam logic [9:0] H_ACTIVE = 10'd640;
    localparam logic [9:0] H_FRONT  = 10'd16;
    localparam logic [9:0] H_PULSE  = 10'd96;
    localparam logic [9:0] H_BACK   = 10'd48;

    // Vertical timing (lines)
    localparam logic [9:0] V_ACTIVE = 10'd480;
    localparam logic [9:0] V_FRONT  = 10'd10;
    localparam logic [9:0] V_PULSE  = 10'd2;
    localparam logic [9:0] V_BACK   = 10'd33;

    typedef enum logic [1:0] {
        S_ACTIVE = 2'd0,
        S_FRONT  = 2'd1,
        S_PULSE  = 2'd2,
        S_BACK   = 2'd3
    } state_t;

    state_t      h_state, v_state;
    logic [9:0]  h_counter, v_counter;

    assign sync = 1'b0;
    assign clk  = clock;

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
            blank     <= 1'b1;
        end else begin
            // ---------------- Horizontal FSM ----------------
            line_done <= 1'b0;
            case (h_state)
                S_ACTIVE: begin
                    if (h_counter == H_ACTIVE - 10'd1) begin
                        h_state   <= S_FRONT;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_FRONT: begin
                    if (h_counter == H_FRONT - 10'd1) begin
                        h_state   <= S_PULSE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_PULSE: begin
                    if (h_counter == H_PULSE - 10'd1) begin
                        h_state   <= S_BACK;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                S_BACK: begin
                    if (h_counter == H_BACK - 10'd1) begin
                        h_state   <= S_ACTIVE;
                        h_counter <= 10'd0;
                        line_done <= 1'b1;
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
            // Advances only at the end of each horizontal line
            if (h_state == S_BACK && h_counter == H_BACK - 10'd1) begin
                case (v_state)
                    S_ACTIVE: begin
                        if (v_counter == V_ACTIVE - 10'd1) begin
                            v_state   <= S_FRONT;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_FRONT: begin
                        if (v_counter == V_FRONT - 10'd1) begin
                            v_state   <= S_PULSE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_PULSE: begin
                        if (v_counter == V_PULSE - 10'd1) begin
                            v_state   <= S_BACK;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    S_BACK: begin
                        if (v_counter == V_BACK - 10'd1) begin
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

            // ---------------- Sync Signals ----------------
            hsync <= (h_state != S_PULSE);
            vsync <= (v_state != S_PULSE);

            // ---------------- Pixel Position & Color ----------------
            if (h_state == S_ACTIVE && v_state == S_ACTIVE) begin
                next_x <= h_counter;
                next_y <= v_counter;
                red    <= {color_in[7:5], 5'd0};
                green  <= {color_in[4:2], 5'd0};
                blue   <= {color_in[1:0], 6'd0};
                blank  <= 1'b0;
            end else begin
                next_x <= 10'd0;
                next_y <= 10'd0;
                red    <= 8'd0;
                green  <= 8'd0;
                blue   <= 8'd0;
                blank  <= 1'b1;
            end
        end
    end

endmodule
