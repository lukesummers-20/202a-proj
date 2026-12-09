module apb_controller (
    input  logic        clk,
    input  logic        reset_n,
    input  logic        select_a_i,
    input  logic        select_b_i,
    input  logic        select_c_i,
    input  logic [31:0] addr_a_i,
    input  logic [31:0] data_a_i,
    input  logic [31:0] addr_b_i,
    input  logic [31:0] data_b_i,
    input  logic [31:0] addr_c_i,
    input  logic [31:0] data_c_i,
    input  logic        apb_pready_i,
    output logic        apb_psel_o,
    output logic        apb_penable_o,
    output logic        apb_pwrite_o,
    output logic [31:0] apb_paddr_o,
    output logic [31:0] apb_pwdata_o
);

    typedef enum logic [1:0] {
        IDLE   = 2'b00,
        SETUP  = 2'b01,
        ACCESS = 2'b10
    } state_t;

    state_t      state, next_state;
    logic [31:0] sel_addr, sel_data;
    logic [3:0]  timeout_cnt;

    // Next-state logic
    always_comb begin
        next_state = state;
        case (state)
            IDLE: begin
                if (select_a_i || select_b_i || select_c_i)
                    next_state = SETUP;
            end
            SETUP: begin
                next_state = ACCESS;
            end
            ACCESS: begin
                if (apb_pready_i)
                    next_state = IDLE;
                else if (timeout_cnt == 4'hF)
                    next_state = IDLE;
            end
            default: next_state = IDLE;
        endcase
    end

    // State register
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            state <= IDLE;
        else
            state <= next_state;
    end

    // Capture address/data in IDLE with priority A > B > C
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            sel_addr <= 32'd0;
            sel_data <= 32'd0;
        end else if (state == IDLE) begin
            if (select_a_i) begin
                sel_addr <= addr_a_i;
                sel_data <= data_a_i;
            end else if (select_b_i) begin
                sel_addr <= addr_b_i;
                sel_data <= data_b_i;
            end else if (select_c_i) begin
                sel_addr <= addr_c_i;
                sel_data <= data_c_i;
            end else begin
                sel_addr <= 32'd0;
                sel_data <= 32'd0;
            end
        end
    end

    // Timeout counter
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n)
            timeout_cnt <= 4'd0;
        else if (state == ACCESS && !apb_pready_i && timeout_cnt != 4'hF)
            timeout_cnt <= timeout_cnt + 4'd1;
        else
            timeout_cnt <= 4'd0;
    end

    // Outputs
    always_comb begin
        apb_psel_o    = 1'b0;
        apb_penable_o = 1'b0;
        apb_pwrite_o  = 1'b0;
        apb_paddr_o   = 32'd0;
        apb_pwdata_o  = 32'd0;
        case (state)
            SETUP: begin
                apb_psel_o   = 1'b1;
                apb_pwrite_o = 1'b1;
                apb_paddr_o  = sel_addr;
                apb_pwdata_o = sel_data;
            end
            ACCESS: begin
                apb_psel_o    = 1'b1;
                apb_penable_o = 1'b1;
                apb_pwrite_o  = 1'b1;
                apb_paddr_o   = sel_addr;
                apb_pwdata_o  = sel_data;
            end
            default: ;
        endcase
    end

endmodule
