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
    logic [3:0]  timeout_counter;
    logic [31:0] sel_addr, sel_data;
    logic [31:0] sel_addr_next, sel_data_next;

    // Next-state logic
    always_comb begin
        next_state    = current_state;
        sel_addr_next = sel_addr;
        sel_data_next = sel_data;
        case (current_state)
            IDLE: begin
                sel_addr_next = 32'd0;
                sel_data_next = 32'd0;
                if (!apb_psel_o && !apb_penable_o) begin
                    if (select_a_i) begin
                        sel_addr_next = addr_a_i;
                        sel_data_next = data_a_i;
                        next_state    = SETUP;
                    end else if (select_b_i) begin
                        sel_addr_next = addr_b_i;
                        sel_data_next = data_b_i;
                        next_state    = SETUP;
                    end else if (select_c_i) begin
                        sel_addr_next = addr_c_i;
                        sel_data_next = data_c_i;
                        next_state    = SETUP;
                    end
                end
            end
            SETUP: begin
                next_state = ACCESS;
            end
            ACCESS: begin
                if (apb_pready_i || (timeout_counter == 4'd15)) begin
                    next_state    = IDLE;
                    sel_addr_next = 32'd0;
                    sel_data_next = 32'd0;
                end
            end
            default: begin
                next_state    = IDLE;
                sel_addr_next = 32'd0;
                sel_data_next = 32'd0;
            end
        endcase
    end

    // State and captured address/data registers
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            current_state <= IDLE;
            sel_addr      <= 32'd0;
            sel_data      <= 32'd0;
        end else begin
            current_state <= next_state;
            sel_addr      <= sel_addr_next;
            sel_data      <= sel_data_next;
        end
    end

    // Timeout counter
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            timeout_counter <= 4'd0;
        end else if ((current_state == ACCESS) && !apb_pready_i && (timeout_counter != 4'd15)) begin
            timeout_counter <= timeout_counter + 4'd1;
        end else begin
            timeout_counter <= 4'd0;
        end
    end

    // Outputs
    always_comb begin
        apb_psel_o    = 1'b0;
        apb_penable_o = 1'b0;
        apb_pwrite_o  = 1'b0;
        apb_paddr_o   = 32'd0;
        apb_pwdata_o  = 32'd0;
        case (current_state)
            SETUP: begin
                apb_psel_o    = 1'b1;
                apb_pwrite_o  = 1'b1;
                apb_paddr_o   = sel_addr;
                apb_pwdata_o  = sel_data;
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
