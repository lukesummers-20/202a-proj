module vga_controller (
    input  logic       clock,       // 25 MHz VGA pixel clock
    input  logic       reset,       // Active-high asynchronous reset
    input  logic [7:0] color_in,    // RRRGGGBB pixel color
    output logic       hsync,       // Horizontal sync (HIGH active per spec)
    output logic       vsync,       // Vertical sync (HIGH active per spec)
    output logic [7:0] red,
    output logic [7:0] green,
    output logic [7:0] blue,
    output logic [9:0] next_x,      // Current pixel X within active area
    output logic [9:0] next_y,      // Current pixel Y within active area
    output logic       sync,        // Held constant at 0
    output logic       clk,         // VGA clock, directly from clock
    output logic       blank,       // High during blanking intervals
    output logic       line_done    // Pulses high at end of each horizontal line
);

    // Horizontal timing parameters
    localparam logic [9:0] H_ACTIVE = 10'd640;
    localparam logic [9:0] H_FRONT  = 10'd16;
    localparam logic [9:0] H_PULSE  = 10'd96;
    localparam logic [9:0] H_BACK   = 10'd48;

    // Vertical timing parameters
    localparam logic [9:0] V_ACTIVE = 10'd480;
    localparam logic [9:0] V_FRONT  = 10'd10;
    localparam logic [9:0] V_PULSE  = 10'd2;
    localparam logic [9:0] V_BACK   = 10'd33;

    typedef enum logic [1:0] {
        ST_ACTIVE = 2'd0,
        ST_FRONT  = 2'd1,
        ST_PULSE  = 2'd2,
        ST_BACK   = 2'd3
    } state_t;

    state_t      h_state;
    state_t      v_state;
    logic [9:0]  h_counter;
    logic [9:0]  v_counter;

    logic        h_active;
    logic        v_active;
    logic        line_end;

    assign clk    = clock;
    assign sync   = 1'b0;
    assign h_active = (h_state == ST_ACTIVE);
    assign v_active = (v_state == ST_ACTIVE);
    assign line_end = (h_state == ST_BACK) && (h_counter == H_BACK - 10'd1);

    always_ff @(posedge clock or posedge reset) begin
        if (reset) begin
            h_state   <= ST_ACTIVE;
            v_state   <= ST_ACTIVE;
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
            line_done <= line_end;

            case (h_state)
                ST_ACTIVE: begin
                    if (h_counter == H_ACTIVE - 10'd1) begin
                        h_state   <= ST_FRONT;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                ST_FRONT: begin
                    if (h_counter == H_FRONT - 10'd1) begin
                        h_state   <= ST_PULSE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                ST_PULSE: begin
                    if (h_counter == H_PULSE - 10'd1) begin
                        h_state   <= ST_BACK;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                ST_BACK: begin
                    if (h_counter == H_BACK - 10'd1) begin
                        h_state   <= ST_ACTIVE;
                        h_counter <= 10'd0;
                    end else begin
                        h_counter <= h_counter + 10'd1;
                    end
                end
                default: begin
                    h_state   <= ST_ACTIVE;
                    h_counter <= 10'd0;
                end
            endcase

            // ---------------- Vertical FSM ----------------
            if (line_end) begin
                case (v_state)
                    ST_ACTIVE: begin
                        if (v_counter == V_ACTIVE - 10'd1) begin
                            v_state   <= ST_FRONT;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    ST_FRONT: begin
                        if (v_counter == V_FRONT - 10'd1) begin
                            v_state   <= ST_PULSE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    ST_PULSE: begin
                        if (v_counter == V_PULSE - 10'd1) begin
                            v_state   <= ST_BACK;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    ST_BACK: begin
                        if (v_counter == V_BACK - 10'd1) begin
                            v_state   <= ST_ACTIVE;
                            v_counter <= 10'd0;
                        end else begin
                            v_counter <= v_counter + 10'd1;
                        end
                    end
                    default: begin
                        v_state   <= ST_ACTIVE;
                        v_counter <= 10'd0;
                    end
                endcase
            end

            // ---------------- Sync outputs ----------------
            hsync <= (h_state != ST_PULSE);
            vsync <= (v_state != ST_PULSE);

            // ---------------- Blanking & pixel position ----------------
            blank <= ~(h_active & v_active);

            next_x <= (h_active & v_active) ? h_counter : 10'd0;
            next_y <= (h_active & v_active) ? v_counter : 10'd0;

            // ---------------- Color output ----------------
            if (h_active & v_active) begin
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
