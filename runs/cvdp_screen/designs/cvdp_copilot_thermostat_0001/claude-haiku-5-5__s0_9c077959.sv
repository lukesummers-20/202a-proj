module thermostat (
    input  wire [5:0] i_temp_feedback,
    input  wire       i_fan_on,
    input  wire       i_enable,
    input  wire       i_fault,
    input  wire       i_clr,
    input  wire       i_clk,
    input  wire       i_rst,
    output reg        o_heater_full,
    output reg        o_heater_medium,
    output reg        o_heater_low,
    output reg        o_aircon_full,
    output reg        o_aircon_medium,
    output reg        o_aircon_low,
    output reg        o_fan,
    output reg  [2:0] o_state
);

    // State encodings
    localparam [2:0] HEAT_LOW   = 3'b000;
    localparam [2:0] HEAT_MED   = 3'b001;
    localparam [2:0] HEAT_FULL  = 3'b010;
    localparam [2:0] AMBIENT    = 3'b011;
    localparam [2:0] COOL_LOW   = 3'b100;
    localparam [2:0] COOL_MED   = 3'b101;
    localparam [2:0] COOL_FULL  = 3'b110;

    // Temperature feedback bits
    wire i_full_cold   = i_temp_feedback[5];
    wire i_medium_cold = i_temp_feedback[4];
    wire i_low_cold    = i_temp_feedback[3];
    wire i_low_hot     = i_temp_feedback[2];
    wire i_medium_hot  = i_temp_feedback[1];
    wire i_full_hot    = i_temp_feedback[0];

    reg [2:0] state_n;

    // Next-state logic
    always @(*) begin
        if (i_clr)
            state_n = AMBIENT;
        else if (i_fault)
            state_n = o_state;          // hold state while faulted
        else if (!i_enable)
            state_n = AMBIENT;
        else if (i_full_cold)
            state_n = HEAT_FULL;
        else if (i_medium_cold)
            state_n = HEAT_MED;
        else if (i_low_cold)
            state_n = HEAT_LOW;
        else if (i_full_hot)
            state_n = COOL_FULL;
        else if (i_medium_hot)
            state_n = COOL_MED;
        else if (i_low_hot)
            state_n = COOL_LOW;
        else
            state_n = AMBIENT;
    end

    // State and output registers
    wire act = i_enable & ~i_fault;
    wire heat_or_cool_n = (state_n == HEAT_LOW)  || (state_n == HEAT_MED)  ||
                          (state_n == HEAT_FULL) || (state_n == COOL_LOW)  ||
                          (state_n == COOL_MED)  || (state_n == COOL_FULL);

    always @(posedge i_clk or negedge i_rst) begin
        if (!i_rst) begin
            o_state         <= AMBIENT;
            o_heater_full   <= 1'b0;
            o_heater_medium <= 1'b0;
            o_heater_low    <= 1'b0;
            o_aircon_full   <= 1'b0;
            o_aircon_medium <= 1'b0;
            o_aircon_low    <= 1'b0;
            o_fan           <= 1'b0;
        end else begin
            o_state         <= state_n;
            o_heater_full   <= act & (state_n == HEAT_FULL);
            o_heater_medium <= act & (state_n == HEAT_MED);
            o_heater_low    <= act & (state_n == HEAT_LOW);
            o_aircon_full   <= act & (state_n == COOL_FULL);
            o_aircon_medium <= act & (state_n == COOL_MED);
            o_aircon_low    <= act & (state_n == COOL_LOW);
            o_fan           <= act & (i_fan_on | heat_or_cool_n);
        end
    end

endmodule
