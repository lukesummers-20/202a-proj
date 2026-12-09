module apb_controller (
    input  logic        clk,
    input  logic        reset_n,

    // Event select inputs (pulse, synchronous to clk)
    input  logic        select_a_i,
    input  logic        select_b_i,
    input  logic        select_c_i,

    // Event address / data inputs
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
        IDLE   = 2'b00,
        SETUP  = 2'b01,
        ACCESS = 2'b10
    } state_t;

    state_t      state_q;
    logic [3:0]  timeout_cnt_q;

    // Any event select pending in IDLE
    logic any_select;
    assign any_select = select_a_i | select_b_i | select_c_i;

    // -------------------------------------------------------------------------
    // Sequential logic
    // -------------------------------------------------------------------------
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state_q        <= IDLE;
            timeout_cnt_q  <= 4'd0;
            apb_psel_o     <= 1'b0;
            apb_penable_o  <= 1'b0;
            apb_pwrite_o   <= 1'b0;
            apb_paddr_o    <= 32'd0;
            apb_pwdata_o   <= 32'd0;
        end else begin
            case (state_q)
                // -------------------------------------------------------------
                // IDLE: wait for an event; priority A > B > C.
                // Capture address/data and move to SETUP.
                // -------------------------------------------------------------
                IDLE: begin
                    timeout_cnt_q <= 4'd0;
                    if (select_a_i) begin
                        state_q       <= SETUP;
                        apb_psel_o    <= 1'b1;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b1;
                        apb_paddr_o   <= addr_a_i;
                        apb_pwdata_o  <= data_a_i;
                    end else if (select_b_i) begin
                        state_q       <= SETUP;
                        apb_psel_o    <= 1'b1;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b1;
                        apb_paddr_o   <= addr_b_i;
                        apb_pwdata_o  <= data_b_i;
                    end else if (select_c_i) begin
                        state_q       <= SETUP;
                        apb_psel_o    <= 1'b1;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b1;
                        apb_paddr_o   <= addr_c_i;
                        apb_pwdata_o  <= data_c_i;
                    end else begin
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                    end
                end

                // -------------------------------------------------------------
                // SETUP: psel/pwrite/addr/wdata already driven; assert penable
                // and enter ACCESS.
                // -------------------------------------------------------------
                SETUP: begin
                    state_q       <= ACCESS;
                    apb_psel_o    <= 1'b1;
                    apb_penable_o <= 1'b1;
                    apb_pwrite_o  <= 1'b1;
                    timeout_cnt_q <= 4'd0;
                end

                // -------------------------------------------------------------
                // ACCESS: wait for pready. Complete on pready, abort on timeout.
                // -------------------------------------------------------------
                ACCESS: begin
                    if (apb_pready_i) begin
                        // Successful transfer: return to IDLE, deassert signals
                        state_q       <= IDLE;
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        timeout_cnt_q <= 4'd0;
                    end else if (timeout_cnt_q == 4'hF) begin
                        // Timeout: abort transaction and return to IDLE
                        state_q       <= IDLE;
                        apb_psel_o    <= 1'b0;
                        apb_penable_o <= 1'b0;
                        apb_pwrite_o  <= 1'b0;
                        apb_paddr_o   <= 32'd0;
                        apb_pwdata_o  <= 32'd0;
                        timeout_cnt_q <= 4'd0;
                    end else begin
                        // Stay in ACCESS, hold signals stable, count the wait
                        timeout_cnt_q <= timeout_cnt_q + 4'd1;
                    end
                end

                default: begin
                    state_q       <= IDLE;
                    apb_psel_o    <= 1'b0;
                    apb_penable_o <= 1'b0;
                    apb_pwrite_o  <= 1'b0;
                    apb_paddr_o   <= 32'd0;
                    apb_pwdata_o  <= 32'd0;
                    timeout_cnt_q <= 4'd0;
                end
            endcase
        end
    end

endmodule
