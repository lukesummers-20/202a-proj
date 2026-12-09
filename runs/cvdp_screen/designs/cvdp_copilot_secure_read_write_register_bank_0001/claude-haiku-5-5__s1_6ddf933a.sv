module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter [p_data_width-1:0] p_unlock_code_0 = 'hAB,
    parameter [p_data_width-1:0] p_unlock_code_1 = 'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable, // 0: write, 1: read
    input  wire                       i_capture_pulse,     // acts as clock
    input  wire                       i_rst_n,             // async active-low reset
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam [1:0] S_LOCKED   = 2'd0;
    localparam [1:0] S_STAGE1   = 2'd1; // code0 accepted at address 0
    localparam [1:0] S_UNLOCKED = 2'd2;

    localparam [p_address_width-1:0] ADDR0 = {p_address_width{1'b0}};
    localparam [p_address_width-1:0] ADDR1 = {{(p_address_width-1){1'b0}}, 1'b1};

    reg [p_data_width-1:0] mem [0:(1<<p_address_width)-1];
    reg [1:0] state;

    wire is_ctrl_addr = (i_addr == ADDR0) || (i_addr == ADDR1);
    wire [p_data_width-1:0] expected_code = (i_addr == ADDR0) ? p_unlock_code_0 : p_unlock_code_1;

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state      <= S_LOCKED;
            o_data_out <= {p_data_width{1'b0}};
        end else if (i_read_write_enable) begin
            // Read operation
            if ((state == S_UNLOCKED) && !is_ctrl_addr)
                o_data_out <= mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
        end else begin
            // Write operation
            o_data_out <= {p_data_width{1'b0}};
            case (state)
                S_LOCKED: begin
                    if (i_addr == ADDR0) begin
                        mem[ADDR0] <= i_data_in;
                        if (i_data_in == p_unlock_code_0)
                            state <= S_STAGE1;
                        else
                            state <= S_LOCKED;
                    end else if (i_addr == ADDR1) begin
                        // Out-of-sequence write to address 1 keeps the bank locked
                        mem[ADDR1] <= i_data_in;
                        state <= S_LOCKED;
                    end
                    // Writes to other addresses are prevented while locked
                end

                S_STAGE1: begin
                    if ((i_addr == ADDR1) && (i_data_in == p_unlock_code_1)) begin
                        mem[ADDR1] <= i_data_in;
                        state <= S_UNLOCKED;
                    end else if ((i_addr == ADDR0) && (i_data_in == p_unlock_code_0)) begin
                        mem[ADDR0] <= i_data_in;
                        state <= S_STAGE1;
                    end else begin
                        // Wrong code or out-of-sequence write: lock
                        state <= S_LOCKED;
                    end
                end

                S_UNLOCKED: begin
                    if (is_ctrl_addr) begin
                        if (i_data_in == expected_code) begin
                            mem[i_addr] <= i_data_in;
                            state <= S_UNLOCKED;
                        end else begin
                            state <= S_LOCKED;
                        end
                    end else begin
                        mem[i_addr] <= i_data_in;
                        state <= S_UNLOCKED;
                    end
                end

                default: state <= S_LOCKED;
            endcase
        end
    end

endmodule
