module apb_controller (
    input  logic        clk,
    input  logic        reset_n,

    // Event triggers (priority: A > B > C)
    input  logic        select_a_i,
    input  logic        select_b_i,
    input  logic        select_c_i,

    // Event payloads
    input  logic [31:0] addr_a_i,
    input  logic [31:0] data_a_i,
    input  logic [31:0] addr_b_i,
    input  logic [31:0] data_b_i,
    input  logic [31:0] addr_c_i,
    input  logic [31:0] data_c_i,

    // APB peripheral response
    input  logic        apb_pready_i,

    // APB outputs
    output logic        apb_psel_o,
    output logic        apb_penable_o,
    output logic        apb_pwrite_o,
    output logic [31:0] apb_paddr_o,
    output logic [31:0] apb_pwdata_o
);

    // -------------------------------------------------------------------------
    // State encoding
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        S_IDLE   = 2'd0,
        S_SETUP  = 2'd1,
        S_ACCESS = 2'd2
    } state_t;

    state_t      state_q;
    logic [31:0] addr_q;
    logic [31:0] data_q;
    logic [3:0]  timeout_cnt_q;

    logic        any_select;
    assign any_select = select_a_i | select_b_i | select_c_i;

    // -------------------------------------------------------------------------
    // Sequential logic: state, captured registers, timeout counter
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state_q       <= S_IDLE;
            addr_q        <= 32'd0;
            data_q        <= 32'd0;
            timeout_cnt_q <= 4'd0;
        end else begin
            case (state_q)
                S_IDLE: begin
                    timeout_cnt_q <= 4'd0;
                    if (any_select) begin
                        // Priority selection and capture of address/data
                        if (select_a_i) begin
                            addr_q <= addr_a_i;
                            data_q <= data_a_i;
                        end else if (select_b_i) begin
                            addr_q <= addr_b_i;
                            data_q <= data_b_i;
                        end else begin
                            addr_q <= addr_c_i;
                            data_q <= data_c_i;
                        end
                        state_q <= S_SETUP;
                    end
                end

                S_SETUP: begin
                    // One-cycle SETUP phase, then move to ACCESS
                    timeout_cnt_q <= 4'd0;
                    state_q       <= S_ACCESS;
                end

                S_ACCESS: begin
                    if (apb_pready_i) begin
                        // Successful completion: return to IDLE, clear counter
                        state_q       <= S_IDLE;
                        timeout_cnt_q <= 4'd0;
                        addr_q        <= 32'd0;
                        data_q        <= 32'd0;
                    end else if (timeout_cnt_q == 4'hF) begin
                        // Timeout: abort transaction and return to IDLE
                        state_q       <= S_IDLE;
                        timeout_cnt_q <= 4'd0;
                        addr_q        <= 32'd0;
                        data_q        <= 32'd0;
                    end else begin
                        timeout_cnt_q <= timeout_cnt_q + 4'd1;
                    end
                end

                default: begin
                    state_q       <= S_IDLE;
                    timeout_cnt_q <= 4'd0;
                end
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Output logic (derived from state and captured registers; all zero in IDLE)
    // -------------------------------------------------------------------------
    always_comb begin
        apb_psel_o    = 1'b0;
        apb_penable_o = 1'b0;
        apb_pwrite_o  = 1'b0;
        apb_paddr_o   = 32'd0;
        apb_pwdata_o  = 32'd0;

        case (state_q)
            S_SETUP: begin
                apb_psel_o    = 1'b1;
                apb_penable_o = 1'b0;
                apb_pwrite_o  = 1'b1;
                apb_paddr_o   = addr_q;
                apb_pwdata_o  = data_q;
            end

            S_ACCESS: begin
                apb_psel_o    = 1'b1;
                apb_penable_o = 1'b1;
                apb_pwrite_o  = 1'b1;
                apb_paddr_o   = addr_q;
                apb_pwdata_o  = data_q;
            end

            default: begin
                apb_psel_o    = 1'b0;
                apb_penable_o = 1'b0;
                apb_pwrite_o  = 1'b0;
                apb_paddr_o   = 32'd0;
                apb_pwdata_o  = 32'd0;
            end
        endcase
    end

endmodule
