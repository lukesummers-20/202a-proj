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
        S_IDLE   = 2'd0,
        S_SETUP  = 2'd1,
        S_ACCESS = 2'd2
    } state_t;

    state_t     state_q;
    logic [3:0] cnt_q;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state_q      <= S_IDLE;
            cnt_q        <= 4'd0;
            apb_psel_o   <= 1'b0;
            apb_penable_o <= 1'b0;
            apb_pwrite_o <= 1'b0;
            apb_paddr_o  <= 32'd0;
            apb_pwdata_o <= 32'd0;
        end else begin
            case (state_q)
                S_IDLE: begin
                    apb_penable_o <= 1'b0;
                    if (select_a_i) begin
                        state_q      <= S_SETUP;
                        apb_psel_o   <= 1'b1;
                        apb_pwrite_o <= 1'b1;
                        apb_paddr_o  <= addr_a_i;
                        apb_pwdata_o <= data_a_i;
                    end else if (select_b_i) begin
                        state_q      <= S_SETUP;
                        apb_psel_o   <= 1'b1;
                        apb_pwrite_o <= 1'b1;
                        apb_paddr_o  <= addr_b_i;
                        apb_pwdata_o <= data_b_i;
                    end else if (select_c_i) begin
                        state_q      <= S_SETUP;
                        apb_psel_o   <= 1'b1;
                        apb_pwrite_o <= 1'b1;
                        apb_paddr_o  <= addr_c_i;
                        apb_pwdata_o <= data_c_i;
                    end
                end

                S_SETUP: begin
                    // Setup cycle ends unconditionally; pready ignored here
                    state_q       <= S_ACCESS;
                    apb_penable_o <= 1'b1;
                    cnt_q         <= 4'd0;
                end

                S_ACCESS: begin
                    if (apb_pready_i || (cnt_q == 4'd15)) begin
                        // Transfer ends normally or by timeout
                        state_q       <= S_IDLE;
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        cnt_q         <= 4'd0;
                    end else begin
                        cnt_q <= cnt_q + 4'd1;
                    end
                end

                default: begin
                    state_q       <= S_IDLE;
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                    cnt_q         <= 4'd0;
                end
            endcase
        end
    end

endmodule
