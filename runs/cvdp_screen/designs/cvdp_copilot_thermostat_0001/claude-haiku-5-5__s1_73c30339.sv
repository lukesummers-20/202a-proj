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

    // Feedback bit aliases
    wire i_full_cold   = i_temp_feedback[5];
    wire i_medium_cold = i_temp_feedback[4];
    wire i_low_cold    = i_temp_feedback[3];
    wire i_low_hot     = i_temp_feedback[2];
    wire i_medium_hot  = i_temp_feedback[1];
    wire i_full_hot    = i_temp_feedback[0];

    reg [2:0] state;
    reg [2:0] next_state;

    // Next-state logic (temperature-driven)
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

    // State register: asynchronous active-low reset
    always @(posedge i_clk or negedge i_rst) begin
        if (!i_rst) begin
            state <= AMBIENT;
        end else if (i_fault) begin
            state <= state;          // hold state while faulted
        end else if (!i_enable) begin
            state <= AMBIENT;       // disabled: move to AMBIENT
        end else if (i_clr) begin
            state <= AMBIENT;       // fault cleared: return to AMBIENT
        end else begin
            state <= next_state;
        end
    end

    // Global output enable: forced off by reset, fault, or disable
    wire en = i_rst & ~i_fault & i_enable;

    // State-decoded raw outputs
    wire raw_heater_full   = (state == HEAT_FULL);
    wire raw_heater_medium = (state == HEAT_MED);
    wire raw_heater_low    = (state == HEAT_LOW);
    wire raw_aircon_full   = (state == COOL_FULL);
    wire raw_aircon_medium = (state == COOL_MED);
    wire raw_aircon_low    = (state == COOL_LOW);

    wire raw_any_active = raw_heater_full | raw_heater_medium | raw_heater_low |
                          raw_aircon_full | raw_aircon_medium | raw_aircon_low;

    // Gated outputs
    assign o_heater_full   = en & raw_heater_full;
    assign o_heater_medium = en & raw_heater_medium;
    assign o_heater_low    = en & raw_heater_low;
    assign o_aircon_full   = en & raw_aircon_full;
    assign o_aircon_medium = en & raw_aircon_medium;
    assign o_aircon_low    = en & raw_aircon_low;
    assign o_fan           = en & (raw_any_active | i_fan_on);

    assign o_state = state;

endmodule
