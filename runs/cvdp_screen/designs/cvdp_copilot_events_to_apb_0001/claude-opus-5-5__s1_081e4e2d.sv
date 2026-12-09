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

    state_t      current_state, next_state;
    logic [3:0]  timeout_cnt;
    logic [31:0] sel_addr, sel_data;
    logic        any_sel;

    // Priority selection
    always_comb begin
        any_sel  = 1'b0;
        sel_addr = 32'd0;
        sel_data = 32'd0;
        if (select_a_i) begin
            any_sel  = 1'b1;
            sel_addr = addr_a_i;
            sel_data = data_a_i;
        end else if (select_b_i) begin
            any_sel  = 1'b1;
            sel_addr = addr_b_i;
            sel_data = data_b_i;
        end else if (select_c_i) begin
            any_sel  = 1'b1;
            sel_addr = addr_c_i;
            sel_data = data_c_i;
        end
    end

    // Next state logic
    always_comb begin
        next_state = current_state;
        case (current_state)
            IDLE: begin
                if (any_sel && !apb_psel_o && !apb_penable_o)
                    next_state = SETUP;
            end
            SETUP: next_state = ACCESS;
            ACCESS: begin
                if (apb_pready_i)
                    next_state = IDLE;
                else if (timeout_cnt == 4'hF)
                    next_state = IDLE;
                else
                    next_state = ACCESS;
            end
            default: next_state = IDLE;
        endcase
    end

    // Sequential logic
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            current_state <= IDLE;
            timeout_cnt   <= 4'd0;
            apb_psel_o    <= 1'b0;
            apb_penable_o <= 1'b0;
            apb_pwrite_o  <= 1'b0;
            apb_paddr_o   <= 32'd0;
            apb_pwdata_o  <= 32'd0;
        end else begin
            current_state <= next_state;

            // timeout counter
            if (current_state == ACCESS && !apb_pready_i && next_state == ACCESS)
                timeout_cnt <= timeout_cnt + 4'd1;
            else
                timeout_cnt <= 4'd0;

            case (next_state)
                IDLE: begin
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                end
                SETUP: begin
                    apb_psel_o    <= 1'b1;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b1;
                    apb_paddr_o   <= sel_addr;
                    apb_pwdata_o  <= sel_data;
                end
                ACCESS: begin
                    apb_psel_o    <= 1'b1;
                    apb_penable_o <= 1'b1;
                    apb_pwrite_o  <= 1'b1;
                    apb_paddr_o   <= apb_paddr_o;
                    apb_pwdata_o  <= apb_pwdata_o;
                end
                default: begin
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                end
            endcase
        end
    end

endmodule
