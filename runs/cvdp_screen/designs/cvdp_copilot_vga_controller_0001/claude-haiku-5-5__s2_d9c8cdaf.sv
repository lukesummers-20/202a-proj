module vga_controller (
    input  logic       clock,      // 25 MHz VGA pixel clock
    input  logic       reset,      // Active-high asynchronous reset
    input  logic [7:0] color_in,   // RRRGGGBB pixel color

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

    // Horizontal timing parameters
    localparam int H_ACTIVE = 640;
    localparam int H_FRONT  = 16;
    localparam int H_PULSE  = 96;
    localparam int H_BACK   = 48;

    // Vertical timing parameters
    localparam int V_ACTIVE = 480;
    localparam int V_FRONT  = 10;
    localparam int V_PULSE  = 2;
    localparam int V_BACK   = 33;

    // Horizontal FSM states
    localparam logic [1:0] H_S_ACTIVE = 2'd0;
    localparam logic [1:0] H_S_FRONT  = 2'd1;
    localparam logic [1:0] H_S_PULSE  = 2'd2;
    localparam logic [1:0] H_S_BACK   = 2'd3;

    // Vertical FSM states
    localparam logic [1:0] V_S_ACTIVE = 2'd0;
    localparam logic [1:0] V_S_FRONT  = 2'd1;
    localparam logic [1:0] V_S_PULSE  = 2'd2;
    localparam logic [1:0] V_S_BACK   = 2'd3;

    logic [1:0] h_state;
    logic [1:0] v_state;
    logic [9:0] h_counter;
    logic [9:0] v_counter;

    // End of a horizontal line (last cycle of back porch)
    wire line_end = (h_state == H_S_BACK) && (h_counter == H_BACK - 1);

    // Clock and sync pass-through
    assign clk  = clock;
    assign sync = 1'b0;

    always_ff @(posedge clock or posedge reset) begin
        if (reset) begin
            h_state   <= H_S_ACTIVE;
            v_state   <= V_S_ACTIVE;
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
            blank     <= 1'b0;
        end else begin
            // ---------------- Output registers ----------------
            line_done <= line_end;

            hsync <= ~(h_state == H_S_PULSE);
            vsync <= ~(v_state == V_S_PULSE);

            blank <= ~((h_state == H_S_ACTIVE) && (v_state == V_S_ACTIVE));

            if ((h_state == H_S_ACTIVE) && (v_state == V_S_ACTIVE)) begin
                red    <= {color_in[7:5], 5'd0};
                green  <= {color_in[4:2], 5'd0};
                blue   <= {color_in[1:0], 6'd0};
                next_x <= h_counter;
                next_y <= v_counter;
            end else begin
                red    <= 8'd0;
                green  <= 8'd0;
                blue   <= 8'd0;
                next_x <= 10'd0;
                next_y <= 10'd0;
            end

            // ---------------- Horizontal FSM ----------------
            case (h_state)
                H_S_ACTIVE: begin
                    if (h_counter == H_ACTIVE - 1) begin
                        h_state   <= H_S_FRONT;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                H_S_FRONT: begin
                    if (h_counter == H_FRONT - 1) begin
                        h_state   <= H_S_PULSE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                H_S_PULSE: begin
                    if (h_counter == H_PULSE - 1) begin
                        h_state   <= H_S_BACK;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                H_S_BACK: begin
                    if (h_counter == H_BACK - 1) begin
                        h_state   <= H_S_ACTIVE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end

                default: begin
                    h_state   <= H_S_ACTIVE;
                    h_counter <= 10'd0;
                end
            endcase

            // ---------------- Vertical FSM ----------------
            // Advances only when the horizontal machine completes a line
            if (line_end) begin
                case (v_state)
                    V_S_ACTIVE: begin
                        if (v_counter == V_ACTIVE - 1) begin
                            v_state   <= V_S_FRONT;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    V_S_FRONT: begin
                        if (v_counter == V_FRONT - 1) begin
                            v_state   <= V_S_PULSE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    V_S_PULSE: begin
                        if (v_counter == V_PULSE - 1) begin
                            v_state   <= V_S_BACK;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    V_S_BACK: begin
                        if (v_counter == V_BACK - 1) begin
                            v_state   <= V_S_ACTIVE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end

                    default: begin
                        v_state   <= V_S_ACTIVE;
                        v_counter <= 10'd0;
                    end
                endcase
            end
        end
    end

endmodule
