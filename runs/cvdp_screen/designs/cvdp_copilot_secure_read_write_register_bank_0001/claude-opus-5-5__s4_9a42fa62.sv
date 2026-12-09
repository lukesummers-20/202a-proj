module secure_read_write_register_bank #(
    parameter p_address_width = 8,
    parameter p_data_width    = 8,
    parameter p_unlock_code_0 = 8'hAB,
    parameter p_unlock_code_1 = 8'hCD
)(
    input  wire [p_address_width-1:0] i_addr,
    input  wire [p_data_width-1:0]    i_data_in,
    input  wire                       i_read_write_enable,
    input  wire                       i_capture_pulse,
    input  wire                       i_rst_n,
    output reg  [p_data_width-1:0]    o_data_out
);

    localparam DEPTH = (1 << p_address_width);

    reg [p_data_width-1:0] r_mem [0:DEPTH-1];
    reg                    r_stage0;   // code0 correctly written on previous capture
    reg                    r_unlocked;

    wire [p_data_width-1:0] w_code0 = p_unlock_code_0;
    wire [p_data_width-1:0] w_code1 = p_unlock_code_1;

    integer i;

    always @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            r_stage0   <= 1'b0;
            r_unlocked <= 1'b0;
            o_data_out <= {p_data_width{1'b0}};
            for (i = 0; i < DEPTH; i = i + 1)
                r_mem[i] <= {p_data_width{1'b0}};
        end else begin
            // default: unlock sequence stage only lives for one capture
            r_stage0 <= 1'b0;

            if (!i_read_write_enable) begin
                // ---------------- WRITE ----------------
                o_data_out <= {p_data_width{1'b0}};
                if (i_addr == {p_address_width{1'b0}}) begin
                    r_mem[i_addr] <= i_data_in;
                    if (i_data_in == w_code0) begin
                        r_stage0 <= 1'b1;
                    end else begin
                        r_unlocked <= 1'b0;
                    end
                end else if (i_addr == {{(p_address_width-1){1'b0}},1'b1}) begin
                    r_mem[i_addr] <= i_data_in;
                    if (i_data_in == w_code1) begin
                        if (r_stage0)
                            r_unlocked <= 1'b1;
                    end else begin
                        r_unlocked <= 1'b0;
                    end
                end else begin
                    if (r_unlocked)
                        r_mem[i_addr] <= i_data_in;
                end
            end else begin
                // ---------------- READ ----------------
                if (r_unlocked &&
                    (i_addr != {p_address_width{1'b0}}) &&
                    (i_addr != {{(p_address_width-1){1'b0}},1'b1}))
                    o_data_out <= r_mem[i_addr];
                else
                    o_data_out <= {p_data_width{1'b0}};
            end
        end
    end

endmodule
