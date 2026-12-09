module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter p_unlock_code_0 = 8'hAB,
    parameter p_unlock_code_1 = 8'hCD
) (
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable,
    input  wire                       i_capture_pulse,
    input  wire                       i_rst_n,
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam [1:0] S_LOCKED   = 2'd0,
                     S_CODE0_OK = 2'd1,
                     S_UNLOCKED = 2'd2;

    localparam integer DEPTH = (1 << p_address_width);

    reg [p_data_width-1:0] r_mem [0:DEPTH-1];
    reg [1:0]              r_state;

    wire w_write    = ~i_read_write_enable;
    wire w_addr0    = (i_addr == {p_address_width{1'b0}});
    wire w_addr1    = (i_addr == {{(p_address_width-1){1'b0}}, 1'b1});
    wire w_code0_ok = (i_data_in == p_unlock_code_0[p_data_width-1:0]);
    wire w_code1_ok = (i_data_in == p_unlock_code_1[p_data_width-1:0]);

    // Unlock state machine
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_state <= S_LOCKED;
        end else begin
            case (r_state)
                S_LOCKED: begin
                    if (w_write && w_addr0 && w_code0_ok)
                        r_state <= S_CODE0_OK;
                    else
                        r_state <= S_LOCKED;
                end
                S_CODE0_OK: begin
                    if (w_write && w_addr1 && w_code1_ok)
                        r_state <= S_UNLOCKED;
                    else if (w_write && w_addr0 && w_code0_ok)
                        r_state <= S_CODE0_OK;
                    else
                        r_state <= S_LOCKED;
                end
                S_UNLOCKED: begin
                    if (w_write && w_addr0)
                        r_state <= w_code0_ok ? S_CODE0_OK : S_LOCKED;
                    else if (w_write && w_addr1)
                        r_state <= w_code1_ok ? S_UNLOCKED : S_LOCKED;
                    else
                        r_state <= S_UNLOCKED;
                end
                default: r_state <= S_LOCKED;
            endcase
        end
    end

    // Memory write
    always @(posedge i_capture_pulse) begin
        if (w_write) begin
            if (w_addr0 || w_addr1 || (r_state == S_UNLOCKED))
                r_mem[i_addr] <= i_data_in;
        end
    end

    // Read output
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (i_read_write_enable && (r_state == S_UNLOCKED) && !w_addr0 && !w_addr1)
                o_data_out <= r_mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
        end
    end

endmodule
