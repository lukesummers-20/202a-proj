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
    // State definition
    // -------------------------------------------------------------------------
    typedef enum logic [1:0] {
        IDLE   = 2'd0,
        SETUP  = 2'd1,
        ACCESS = 2'd2
    } state_t;

    state_t      state;
    logic [3:0]  timeout_cnt;

    // -------------------------------------------------------------------------
    // Event selection (fixed priority: A > B > C)
    // -------------------------------------------------------------------------
    logic        any_sel;
    logic [31:0] sel_addr;
    logic [31:0] sel_data;

    assign any_sel = select_a_i | select_b_i | select_c_i;

    always_comb begin
        if (select_a_i) begin
            sel_addr = addr_a_i;
            sel_data = data_a_i;
        end
        else if (select_b_i) begin
            sel_addr = addr_b_i;
            sel_data = data_b_i;
        end
        else if (select_c_i) begin
            sel_addr = addr_c_i;
            sel_data = data_c_i;
        end
        else begin
            sel_addr = 32'd0;
            sel_data = 32'd0;
        end
    end

    // -------------------------------------------------------------------------
    // FSM and output registers
    // -------------------------------------------------------------------------
    localparam logic [3:0] TIMEOUT_LIMIT = 4'd14; // 15th wait cycle aborts

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state         <= IDLE;
            timeout_cnt   <= 4'd0;
            apb_psel_o    <= 1'b0;
            apb_penable_o <= 1'b0;
            apb_pwrite_o  <= 1'b0;
            apb_paddr_o   <= 32'd0;
            apb_pwdata_o  <= 32'd0;
        end
        else begin
            case (state)
                IDLE: begin
                    timeout_cnt <= 4'd0;
                    if (any_sel) begin
                        // Capture selected event and enter SETUP
                        apb_psel_o    <= 1'b1;
                        apb_pwrite_o  <= 1'b1;
                        apb_paddr_o   <= sel_addr;
                        apb_pwdata_o  <= sel_data;
                        apb_penable_o <= 1'b0;
                        state         <= SETUP;
                    end
                    else begin
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                    end
                end

                SETUP: begin
                    // Address/data/psel/pwrite held stable; assert penable
                    apb_psel_o    <= 1'b1;
                    apb_pwrite_o  <= 1'b1;
                    apb_penable_o <= 1'b1;
                    timeout_cnt   <= 4'd0;
                    state         <= ACCESS;
                end

                ACCESS: begin
                    if (apb_pready_i) begin
                        // Successful transfer: deassert and return to IDLE
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        timeout_cnt   <= 4'd0;
                        state         <= IDLE;
                    end
                    else if (timeout_cnt == TIMEOUT_LIMIT) begin
                        // Peripheral did not respond in time: abort transaction
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        timeout_cnt   <= 4'd0;
                        state         <= IDLE;
                    end
                    else begin
                        // Keep stalling in ACCESS, count wait cycles
                        timeout_cnt <= timeout_cnt + 4'd1;
                    end
                end

                default: begin
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                    timeout_cnt   <= 4'd0;
                    state         <= IDLE;
                end
            endcase
        end
    end

endmodule
