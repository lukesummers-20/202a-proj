module thermostat (
    input  wire [5:0] i_temp_feedback,  // [5]=full_cold [4]=medium_cold [3]=low_cold [2]=low_hot [1]=medium_hot [0]=full_hot
    input  wire       i_fan_on,
    input  wire       i_enable,
    input  wire       i_fault,
    input  wire       i_clr,
    input  wire       i_clk,
    input  wire       i_rst,            // asynchronous, active low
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
    localparam [2:0] HEAT_LOW  = 3'b000;
    localparam [2:0] HEAT_MED  = 3'b001;
    localparam [2:0] HEAT_FULL = 3'b010;
    localparam [2:0] AMBIENT   = 3'b011;
    localparam [2:0] COOL_LOW  = 3'b100;
    localparam [2:0] COOL_MED  = 3'b101;
    localparam [2:0] COOL_FULL = 3'b110;

    wire i_full_cold   = i_temp_feedback[5];
    wire i_medium_cold = i_temp_feedback[4];
    wire i_low_cold    = i_temp_feedback[3];
    wire i_low_hot     = i_temp_feedback[2];
    wire i_medium_hot  = i_temp_feedback[1];
    wire i_full_hot    = i_temp_feedback[0];

    reg [2:0] next_state;

    // Next-state logic
    always @(*) begin
        if (i_clr || i_fault || !i_enable) begin
            // Clear / fault / disable: return to AMBIENT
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

    // State and registered output logic
    reg hf, hm, hl, af, am, al;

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
            o_state <= next_state;

            // Decode the next state into outputs
            hf = 1'b0; hm = 1'b0; hl = 1'b0;
            af = 1'b0; am = 1'b0; al = 1'b0;
            case (next_state)
                HEAT_FULL: hf = 1'b1;
                HEAT_MED:  hm = 1'b1;
                HEAT_LOW:  hl = 1'b1;
                COOL_FULL: af = 1'b1;
                COOL_MED:  am = 1'b1;
                COOL_LOW:  al = 1'b1;
                default: ;   // AMBIENT and invalid codes: all zero
            endcase

            if (i_fault || !i_enable) begin
                // Fault or disable overrides all outputs
                o_heater_full   <= 1'b0;
                o_heater_medium <= 1'b0;
                o_heater_low    <= 1'b0;
                o_aircon_full   <= 1'b0;
                o_aircon_medium <= 1'b0;
                o_aircon_low    <= 1'b0;
                o_fan           <= 1'b0;
            end else begin
                o_heater_full   <= hf;
                o_heater_medium <= hm;
                o_heater_low    <= hl;
                o_aircon_full   <= af;
                o_aircon_medium <= am;
                o_aircon_low    <= al;
                o_fan           <= hf | hm | hl | af | am | al | i_fan_on;
            end
        end
    end

endmodule
