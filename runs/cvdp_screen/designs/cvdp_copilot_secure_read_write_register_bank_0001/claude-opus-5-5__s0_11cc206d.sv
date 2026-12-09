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
    reg r_unlocked;   // bank unlocked

    wire w_write     = ~i_read_write_enable;
    wire w_read      =  i_read_write_enable;
    wire w_addr0     = (i_addr == {p_address_width{1'b0}});
    wire w_addr1     = (i_addr == {{(p_address_width-1){1'b0}}, 1'b1});
    wire w_code0     = (i_data_in == p_unlock_code_0[p_data_width-1:0]);
    wire w_code1     = (i_data_in == p_unlock_code_1[p_data_width-1:0]);

    // Unlock state machine
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_code0_ok <= 1'b0;
            r_unlocked <= 1'b0;
        end else begin
            if (w_write && w_addr0) begin
                if (w_code0) begin
                    r_code0_ok <= 1'b1;
                end else begin
                    r_code0_ok <= 1'b0;
                    r_unlocked <= 1'b0;
                end
            end else if (w_write && w_addr1) begin
                if (w_code1 && (r_code0_ok || r_unlocked)) begin
                    r_unlocked <= 1'b1;
                end else begin
                    r_unlocked <= 1'b0;
                end
                r_code0_ok <= 1'b0;
            end else begin
                // sequence must be consecutive
                r_code0_ok <= 1'b0;
            end
        end
    end

    // Register bank write
    always @(posedge i_capture_pulse) begin
        if (w_write && r_unlocked && !w_addr0 && !w_addr1) begin
            r_mem[i_addr] <= i_data_in;
        end
    end

    // Read data output
    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            o_data_out <= {p_data_width{1'b0}};
        end else begin
            if (w_read && r_unlocked && !w_addr0 && !w_addr1)
                o_data_out <= r_mem[i_addr];
            else
                o_data_out <= {p_data_width{1'b0}};
        end
    end

endmodule
