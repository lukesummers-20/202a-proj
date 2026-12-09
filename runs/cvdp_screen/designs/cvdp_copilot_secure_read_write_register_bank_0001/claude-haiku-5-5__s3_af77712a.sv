module secure_read_write_register_bank #(
    parameter p_address_width   = 8,
    parameter p_data_width      = 8,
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
    localparam [1:0] S_HALF     = 2'd1;  // unlock code 0 accepted, awaiting code 1
    localparam [1:0] S_UNLOCKED = 2'd2;

    reg [p_data_width-1:0] mem [0:(1<<p_address_width)-1];
    reg [1:0]              state;

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            state      <= S_LOCKED;
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (i_read_write_enable) begin
                // Read operation
                if (state == S_UNLOCKED && (i_addr != 0) && (i_addr != 1))
                    o_data_out <= mem[i_addr];
                else
                    o_data_out <= {p_data_width{1'b0}};
            end else begin
                // Write operation: output defaults to 0
                o_data_out <= {p_data_width{1'b0}};

                case (state)
                    S_UNLOCKED: begin
                        if (i_addr == 0) begin
                            if (i_data_in == p_unlock_code_0)
                                mem[i_addr] <= i_data_in;
                            else
                                state <= S_LOCKED;
                        end else if (i_addr == 1) begin
                            if (i_data_in == p_unlock_code_1)
                                mem[i_addr] <= i_data_in;
                            else
                                state <= S_LOCKED;
                        end else begin
                            mem[i_addr] <= i_data_in;
                        end
                    end

                    S_HALF: begin
                        // Expecting unlock code 1 at address 1
                        if (i_addr == 1 && i_data_in == p_unlock_code_1)
                            state <= S_UNLOCKED;
                        else
                            state <= S_LOCKED;
                    end

                    default: begin // S_LOCKED
                        // Expecting unlock code 0 at address 0
                        if (i_addr == 0 && i_data_in == p_unlock_code_0)
                            state <= S_HALF;
                        else
                            state <= S_LOCKED;
                    end
                endcase
            end
        end
    end

endmodule
