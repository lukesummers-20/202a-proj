// rtl/apb_controller.sv
// APB write-only controller with event-based triggers (A > B > C priority)
// and a timeout mechanism for the ACCESS phase.

module apb_controller (
    input  logic        clk,
    input  logic        reset_n,      // active-low asynchronous reset

    // Event triggers (single-cycle pulses)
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

    // APB master outputs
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
        IDLE   = 2'd0,
        SETUP  = 2'd1,
        ACCESS = 2'd2
    } state_t;

    state_t      state;
    logic [3:0]  wait_cnt;   // counts ACCESS cycles with apb_pready_i low

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state         <= IDLE;
            wait_cnt      <= 4'd0;
            apb_psel_o    <= 1'b0;
            apb_penable_o <= 1'b0;
            apb_pwrite_o  <= 1'b0;
            apb_paddr_o   <= 32'd0;
            apb_pwdata_o  <= 32'd0;
        end else begin
            case (state)
                // -------------------------------------------------------------
                // IDLE: wait for an event; capture address/data by priority
                // -------------------------------------------------------------
                IDLE: begin
                    if (select_a_i || select_b_i || select_c_i) begin
                        if (select_a_i) begin
                            apb_paddr_o  <= addr_a_i;
                            apb_pwdata_o <= data_a_i;
                        end else if (select_b_i) begin
                            apb_paddr_o  <= addr_b_i;
                            apb_pwdata_o <= data_b_i;
                        end else begin
                            apb_paddr_o  <= addr_c_i;
                            apb_pwdata_o <= data_c_i;
                        end
                        apb_psel_o    <= 1'b1;   // SETUP phase begins
                        apb_pwrite_o  <= 1'b1;
                        apb_penable_o <= 1'b0;
                        wait_cnt      <= 4'd0;
                        state         <= SETUP;
                    end else begin
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        wait_cnt      <= 4'd0;
                        state         <= IDLE;
                    end
                end

                // -------------------------------------------------------------
                // SETUP: one cycle, penable low; move to ACCESS with penable high
                // -------------------------------------------------------------
                SETUP: begin
                    apb_psel_o    <= 1'b1;
                    apb_pwrite_o  <= 1'b1;
                    apb_penable_o <= 1'b1;
                    wait_cnt      <= 4'd0;
                    state         <= ACCESS;
                end

                // -------------------------------------------------------------
                // ACCESS: wait for pready; timeout after 15 wait cycles
                // -------------------------------------------------------------
                ACCESS: begin
                    if (apb_pready_i) begin
                        // Successful transfer: return to IDLE, deassert signals
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        wait_cnt      <= 4'd0;
                        state         <= IDLE;
                    end else if (wait_cnt == 4'd14) begin
                        // 15th consecutive wait cycle without pready: abort
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        wait_cnt      <= 4'd0;
                        state         <= IDLE;
                    end else begin
                        // Hold stable signals, keep counting wait cycles
                        wait_cnt      <= wait_cnt + 4'd1;
                        state         <= ACCESS;
                    end
                end

                default: begin
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                    wait_cnt      <= 4'd0;
                    state         <= IDLE;
                end
            endcase
        end
    end

endmodule
