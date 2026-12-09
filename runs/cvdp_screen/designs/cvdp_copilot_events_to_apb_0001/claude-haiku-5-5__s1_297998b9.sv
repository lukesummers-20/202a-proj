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

    // APB master outputs (write-only)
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
    logic [31:0] addr_q;
    logic [31:0] data_q;
    logic [3:0]  wait_cnt;

    wire any_select = select_a_i | select_b_i | select_c_i;

    // State, capture, and timeout logic
    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            state    <= IDLE;
            addr_q   <= '0;
            data_q   <= '0;
            wait_cnt <= '0;
        end else begin
            case (state)
                IDLE: begin
                    wait_cnt <= '0;
                    if (select_a_i) begin
                        addr_q <= addr_a_i;
                        data_q <= data_a_i;
                        state  <= SETUP;
                    end else if (select_b_i) begin
                        addr_q <= addr_b_i;
                        data_q <= data_b_i;
                        state  <= SETUP;
                    end else if (select_c_i) begin
                        addr_q <= addr_c_i;
                        data_q <= data_c_i;
                        state  <= SETUP;
                    end
                end

                SETUP: begin
                    // Outputs are driven from SETUP-state decode; move to ACCESS
                    state <= ACCESS;
                end

                ACCESS: begin
                    if (apb_pready_i) begin
                        // Successful transfer: return to IDLE, clear counter
                        state    <= IDLE;
                        wait_cnt <= '0;
                    end else if (wait_cnt == 4'hF) begin
                        // Timeout: abort transaction and return to IDLE
                        state    <= IDLE;
                        wait_cnt <= '0;
                    end else begin
                        wait_cnt <= wait_cnt + 4'd1;
                    end
                end

                default: begin
                    state    <= IDLE;
                    wait_cnt <= '0;
                end
            endcase
        end
    end

    // APB outputs (driven from registered state; all zero in IDLE)
    assign apb_psel_o    = (state != IDLE);
    assign apb_pwrite_o  = (state != IDLE);
    assign apb_penable_o = (state == ACCESS);
    assign apb_paddr_o   = (state != IDLE) ? addr_q : 32'd0;
    assign apb_pwdata_o  = (state != IDLE) ? data_q : 32'd0;

endmodule
