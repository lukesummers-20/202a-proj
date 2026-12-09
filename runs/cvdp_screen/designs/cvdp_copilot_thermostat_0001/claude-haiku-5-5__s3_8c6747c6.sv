module thermostat (
    input  wire       i_clk,
    input  wire       i_rst,           // asynchronous active-low reset
    input  wire [5:0] i_temp_feedback,
    input  wire       i_fan_on,
    input  wire       i_enable,
    input  wire       i_fault,
    input  wire       i_clr,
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

    reg [2:0] state;
    reg [2:0] next_state;

    // Next-state logic
    always @(*) begin
        if (i_clr) begin
            next_state = AMBIENT;
        end else if (i_fault || !i_enable) begin
            next_state = AMBIENT;
        end else if (i_full_cold) begin
            next_state = HEAT_FULL;
        end else if (i_medium_cold) begin
            next_state = HEAT_MED;
        end else if (i_low_cold) begin
            next_state = HEAT_LOW;
        end else if (i_full_hot) begin
            next_state = COOL_FULL;
        end else if (i_medium_hot) begin
            next_state = COOL_MED;
        end else if (i_low_hot) begin
            next_state = COOL_LOW;
        end else begin
            next_state = AMBIENT;
        end
    end

    // State register
    always @(posedge i_clk or negedge i_rst) begin
        if (!i_rst)
            state <= AMBIENT;
        else
            state <= next_state;
    end

    // Global override: outputs active only when enabled and no fault
    wire active = i_enable & ~i_fault;

    // State-based heater/aircon decode
    wire s_heat_full  = (state == HEAT_FULL);
    wire s_heat_med   = (state == HEAT_MED);
    wire s_heat_low   = (state == HEAT_LOW);
    wire s_cool_full  = (state == COOL_FULL);
    wire s_cool_med   = (state == COOL_MED);
    wire s_cool_low   = (state == COOL_LOW);

    assign o_heater_full   = active & s_heat_full;
    assign o_heater_medium = active & s_heat_med;
    assign o_heater_low    = active & s_heat_low;
    assign o_aircon_full   = active & s_cool_full;
    assign o_aircon_medium = active & s_cool_med;
    assign o_aircon_low    = active & s_cool_low;

    wire any_hvac_active = s_heat_full | s_heat_med | s_heat_low |
                           s_cool_full | s_cool_med | s_cool_low;

    assign o_fan = active & (any_hvac_active | i_fan_on);

    assign o_state = state;

endmodule
