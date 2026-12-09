module secure_read_write_register_bank #(
    parameter p_address_width  = 8,
    parameter p_data_width     = 8,
    parameter p_unlock_code_0  = 8'hAB,
    parameter p_unlock_code_1  = 8'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable, // 0: write, 1: read
    input  wire                       i_capture_pulse,     // acts as clock
    input  wire                       i_rst_n,             // async active-low reset of unlock FSM
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam [1:0] S_IDLE    = 2'd0; // locked, waiting for unlock code 0 at address 0
    localparam [1:0] S_STAGE1  = 2'd1; // code 0 received, waiting for trigger code at address 1
    localparam [1:0] S_UNLOCKED = 2'd2;

    reg [1:0] state;

    reg [p_data_width-1:0] mem [0:(1<<p_address_width)-1];

    integer k;
    initial begin
        for (k = 0; k < (1<<p_address_width); k = k + 1)
            mem[k] = {p_data_width{1'b0}};
    end

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state      <= S_IDLE;
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (i_read_write_enable) begin
                // ---------------- Read operation ----------------
                // Addresses 0 and 1 are write-only; locked access returns 0.
                if (state == S_UNLOCKED && i_addr > 1)
                    o_data_out <= mem[i_addr];
                else
                    o_data_out <= {p_data_width{1'b0}};

                // Any read while part-way through the unlock sequence aborts it.
                if (state == S_STAGE1)
                    state <= S_IDLE;
            end else begin
                // ---------------- Write operation ----------------
                o_data_out <= {p_data_width{1'b0}};

                case (state)
                    S_IDLE: begin
                        // Only the unlock code 0 written to address 0 is accepted.
                        if (i_addr == 0 && i_data_in == p_unlock_code_0)
                            state <= S_STAGE1;
                        // All other writes are prevented while locked.
                    end

                    S_STAGE1: begin
                        if (i_addr == 1 && i_data_in == p_unlock_code_1)
                            state <= S_UNLOCKED;
                        else if (i_addr == 0 && i_data_in == p_unlock_code_0)
                            state <= S_STAGE1;   // restart of first step
                        else
                            state <= S_IDLE;     // incorrect sequence -> lock
                    end

                    S_UNLOCKED: begin
                        if (i_addr <= 1) begin
                            // Writes to addresses 0/1 must carry the correct code,
                            // otherwise the register bank relocks.
                            if (i_addr == 0 && i_data_in == p_unlock_code_0)
                                state <= S_UNLOCKED;
                            else if (i_addr == 1 && i_data_in == p_unlock_code_1)
                                state <= S_UNLOCKED;
                            else
                                state <= S_IDLE;
                        end else begin
                            mem[i_addr] <= i_data_in;
                        end
                    end

                    default: state <= S_IDLE;
                endcase
            end
        end
    end

endmodule
