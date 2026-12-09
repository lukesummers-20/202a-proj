module thermostat (
    input  wire [5:0] i_temp_feedback,
    input  wire       i_fan_on,
    input  wire       i_enable,
    input  wire       i_fault,
    input  wire       i_clr,
    input  wire       i_clk,
    input  wire       i_rst,
    output wire       o_heater_full,
    output wire       o_heater_medium,
    output wire       o_heater_low,
    output wire       o_aircon_full,
    output wire       o_aircon_medium,
    output wire       o_aircon_low,
    output wire       o_fan,
    output wire [2:0] o_state
);

    // State encoding
    localparam [2:0] HEAT_LOW  = 3'b000;
    localparam [2:0] HEAT_MED  = 3'b001;
    localparam [2:0] HEAT_FULL = 3'b010;
    localparam [2:0] AMBIENT   = 3'b011;
    localparam [2:0] COOL_LOW  = 3'b100;
    localparam [2:0] COOL_MED  = 3'b101;
    localparam [2:0] COOL_FULL = 3'b110;

    // Temperature feedback decode
    wire i_full_cold   = i_temp_feedback[5];
    wire i_medium_cold = i_temp_feedback[4];
    wire i_low_cold    = i_temp_feedback[3];
    wire i_low_hot     = i_temp_feedback[2];
    wire i_medium_hot  = i_temp_feedback[1];
    wire i_full_hot    = i_temp_feedback[0];

    reg  [2:0] state;
    reg  [2:0] next_state;

    // Next-state logic (feedback-driven)
    always @(*) begin
        if (i_full_cold)
            next_state = HEAT_FULL;
        else if (i_medium_cold)
            next_state = HEAT_MED;
        else if (i_low_cold)
            next_state = HEAT_LOW;
        else if (i_full_hot)
            next_state = COOL_FULL;
        else if (i_medium_hot)
            next_state = COOL_MED;
        else if (i_low_hot)
            next_state = COOL_LOW;
        else
            next_state = AMBIENT;
    end

    // State register: async active-low reset, synchronous transitions
    always @(posedge i_clk or negedge i_rst) begin
        if (!i_rst)
            state <= AMBIENT;
        else if (i_fault || !i_enable)
            state <= AMBIENT;          // held off while faulted or disabled
        else if (i_clr)
            state <= AMBIENT;          // clear fault -> AMBIENT
        else
            state <= next_state;
    end

    assign o_state = state;

    // Output enable: forced off by reset, fault, or disable
    wire active = i_rst & ~i_fault & i_enable;

    // Decoded state-based outputs
    wire heat_full_s  = (state == HEAT_FULL);
    wire heat_med_s   = (state == HEAT_MED);
    wire heat_low_s   = (state == HEAT_LOW);
    wire cool_full_s  = (state == COOL_FULL);
    wire cool_med_s   = (state == COOL_MED);
    wire cool_low_s   = (state == COOL_LOW);

    assign o_heater_full   = active & heat_full_s;
    assign o_heater_medium = active & heat_med_s;
    assign o_heater_low    = active & heat_low_s;
    assign o_aircon_full   = active & cool_full_s;
    assign o_aircon_medium = active & cool_med_s;
    assign o_aircon_low    = active & cool_low_s;

    wire any_hvac = heat_full_s | heat_med_s | heat_low_s |
                    cool_full_s | cool_med_s | cool_low_s;

    assign o_fan = active & (any_hvac | i_fan_on);

endmodule
