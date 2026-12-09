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

    state_t      state;
    logic [3:0]  timeout_counter;
    logic [31:0] sel_addr;
    logic [31:0] sel_data;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state           <= IDLE;
            timeout_counter <= 4'd0;
            sel_addr        <= 32'd0;
            sel_data        <= 32'd0;
        end else begin
            case (state)
                IDLE: begin
                    timeout_counter <= 4'd0;
                    if (select_a_i) begin
                        sel_addr <= addr_a_i;
                        sel_data <= data_a_i;
                        state    <= SETUP;
                    end else if (select_b_i) begin
                        sel_addr <= addr_b_i;
                        sel_data <= data_b_i;
                        state    <= SETUP;
                    end else if (select_c_i) begin
                        sel_addr <= addr_c_i;
                        sel_data <= data_c_i;
                        state    <= SETUP;
                    end else begin
                        sel_addr <= 32'd0;
                        sel_data <= 32'd0;
                        state    <= IDLE;
                    end
                end
                SETUP: begin
                    timeout_counter <= 4'd0;
                    state           <= ACCESS;
                end
                ACCESS: begin
                    if (apb_pready_i) begin
                        timeout_counter <= 4'd0;
                        sel_addr        <= 32'd0;
                        sel_data        <= 32'd0;
                        state           <= IDLE;
                    end else if (timeout_counter == 4'd15) begin
                        timeout_counter <= 4'd0;
                        sel_addr        <= 32'd0;
                        sel_data        <= 32'd0;
                        state           <= IDLE;
                    end else begin
                        timeout_counter <= timeout_counter + 4'd1;
                        state           <= ACCESS;
                    end
                end
                default: begin
                    timeout_counter <= 4'd0;
                    sel_addr        <= 32'd0;
                    sel_data        <= 32'd0;
                    state           <= IDLE;
                end
            endcase
        end
    end

    assign apb_psel_o    = (state == SETUP) || (state == ACCESS);
    assign apb_penable_o = (state == ACCESS);
    assign apb_pwrite_o  = apb_psel_o;
    assign apb_paddr_o   = apb_psel_o ? sel_addr : 32'd0;
    assign apb_pwdata_o  = apb_psel_o ? sel_data : 32'd0;

endmodule
