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

    localparam DEPTH = (1 << p_address_width);

    reg [p_data_width-1:0] r_mem [0:DEPTH-1];

    reg r_code0_ok;   // first step of unlock sequence done
    reg r_unlocked;   // register bank unlocked

    wire w_is_addr0 = (i_addr == {p_address_width{1'b0}});
    wire w_is_addr1 = (i_addr == {{(p_address_width-1){1'b0}}, 1'b1});

    wire [p_data_width-1:0] w_code0 = p_unlock_code_0;
    wire [p_data_width-1:0] w_code1 = p_unlock_code_1;

    // Unlock state machine and output logic
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_code0_ok <= 1'b0;
            r_unlocked <= 1'b0;
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (!i_read_write_enable) begin
                // Write operation
                o_data_out <= {p_data_width{1'b0}};
                if (w_is_addr0) begin
                    if (i_data_in == w_code0) begin
                        r_code0_ok <= 1'b1;
                    end else begin
                        r_code0_ok <= 1'b0;
                        r_unlocked <= 1'b0;
                    end
                end else if (w_is_addr1) begin
                    r_code0_ok <= 1'b0;
                    if (i_data_in == w_code1) begin
                        if (r_code0_ok)
                            r_unlocked <= 1'b1;
                    end else begin
                        r_unlocked <= 1'b0;
                    end
                end else begin
                    // sequence must be consecutive
                    r_code0_ok <= 1'b0;
                end
            end else begin
                // Read operation
                r_code0_ok <= 1'b0;
                if (r_unlocked && !w_is_addr0 && !w_is_addr1)
                    o_data_out <= r_mem[i_addr];
                else
                    o_data_out <= {p_data_width{1'b0}};
            end
        end
    end

    // Register bank storage
    always @(posedge i_capture_pulse) begin
        if (!i_read_write_enable) begin
            if (w_is_addr0 || w_is_addr1)
                r_mem[i_addr] <= i_data_in;
            else if (r_unlocked && i_rst_n)
                r_mem[i_addr] <= i_data_in;
        end
    end

endmodule
