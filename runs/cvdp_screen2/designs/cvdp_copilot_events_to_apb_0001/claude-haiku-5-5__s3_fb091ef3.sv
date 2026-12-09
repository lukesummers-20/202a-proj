module apb_controller (
    input  logic        clk,           // clock
    input  logic        reset_n,       // active-low asynchronous reset
    input  logic        select_a_i,    // event A request (highest priority)
    input  logic        select_b_i,    // event B request
    input  logic        select_c_i,    // event C request (lowest priority)
    input  logic [31:0] addr_a_i,      // event A address
    input  logic [31:0] data_a_i,      // event A write data
    input  logic [31:0] addr_b_i,      // event B address
    input  logic [31:0] data_b_i,      // event B write data
    input  logic [31:0] addr_c_i,      // event C address
    input  logic [31:0] data_c_i,      // event C write data
    input  logic        apb_pready_i,  // peripheral ready
    output logic        apb_psel_o,    // APB select (registered)
    output logic        apb_penable_o, // APB enable (registered)
    output logic        apb_pwrite_o,  // APB write (registered)
    output logic [31:0] apb_paddr_o,   // APB address (registered)
    output logic [31:0] apb_pwdata_o   // APB write data (registered)
);

    typedef enum logic [1:0] {
        IDLE   = 2'd0,
        SETUP  = 2'd1,
        ACCESS = 2'd2
    } state_t;

    state_t      state;
    logic [3:0]  cnt;

    logic        any_req;
    logic [31:0] sel_addr;
    logic [31:0] sel_data;

    always_comb begin
        any_req = select_a_i | select_b_i | select_c_i;
        if (select_a_i) begin
            sel_addr = addr_a_i;
            sel_data = data_a_i;
        end else if (select_b_i) begin
            sel_addr = addr_b_i;
            sel_data = data_b_i;
        end else begin
            sel_addr = addr_c_i;
            sel_data = data_c_i;
        end
    end

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state          <= IDLE;
            cnt            <= 4'd0;
            apb_psel_o     <= 1'b0;
            apb_penable_o  <= 1'b0;
            apb_pwrite_o   <= 1'b0;
            apb_paddr_o    <= 32'd0;
            apb_pwdata_o   <= 32'd0;
        end else begin
            case (state)
                IDLE: begin
                    cnt <= 4'd0;
                    if (any_req) begin
                        apb_psel_o    <= 1'b1;
                        apb_pwrite_o  <= 1'b1;
                        apb_penable_o <= 1'b0;
                        apb_paddr_o   <= sel_addr;
                        apb_pwdata_o  <= sel_data;
                        state         <= SETUP;
                    end
                end

                SETUP: begin
                    apb_penable_o <= 1'b1;
                    cnt           <= 4'd0;
                    state         <= ACCESS;
                end

                ACCESS: begin
                    if (apb_pready_i || (cnt == 4'd15)) begin
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        cnt           <= 4'd0;
                        state         <= IDLE;
                    end else begin
                        cnt <= cnt + 4'd1;
                    end
                end

                default: begin
                    state         <= IDLE;
                    cnt           <= 4'd0;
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
