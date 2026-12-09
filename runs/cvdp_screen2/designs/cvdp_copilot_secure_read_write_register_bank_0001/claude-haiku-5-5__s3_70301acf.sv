module secure_read_write_register_bank #(
    parameter p_address_width = 8,       // address width
    parameter p_data_width    = 8,       // data width
    parameter p_unlock_code_0 = 8'hAB,   // unlock code for address 0
    parameter p_unlock_code_1 = 8'hCD    // unlock code for address 1
) (
    input  logic [p_address_width-1:0] i_addr,               // target address
    input  logic [p_data_width-1:0]    i_data_in,            // data to write
    input  logic                       i_read_write_enable,  // 0 = write, 1 = read
    input  logic                       i_capture_pulse,      // clock: operations happen on its rising edge
    input  logic                       i_rst_n,              // asynchronous reset, active low
    output logic [p_data_width-1:0]    o_data_out            // registered read data
);

    // Register storage (no reset required)
    logic [p_data_width-1:0] mem [2**p_address_width];

    // Lock state and unlock-sequence tracking
    logic unlocked;   // 1 = bank unlocked
    logic armed;      // 1 = previous operation was a write of code 0 to address 0

    // Storage write path (no reset on contents)
    always_ff @(posedge i_capture_pulse) begin
        if (!i_read_write_enable && unlocked && (i_addr > 1)) begin
            mem[i_addr] <= i_data_in;
        end
    end

    // Control and output path
    always_ff @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            unlocked    <= 1'b0;
            armed       <= 1'b0;
            o_data_out  <= '0;
        end else begin
            // Default: any operation cancels a pending sequence
            armed      <= 1'b0;
            o_data_out <= '0;

            if (i_read_write_enable) begin
                // Read operation
                if (unlocked && (i_addr > 1))
                    o_data_out <= mem[i_addr];
            end else begin
                // Write operation
                if (i_addr == '0) begin
                    if (i_data_in == p_data_width'(p_unlock_code_0)) begin
                        armed <= 1'b1;          // start a new sequence
                    end else begin
                        unlocked <= 1'b0;       // wrong code locks the bank
                    end
                end else if (i_addr == {{(p_address_width-1){1'b0}}, 1'b1}) begin
                    if (i_data_in == p_data_width'(p_unlock_code_1)) begin
                        if (armed)
                            unlocked <= 1'b1;   // completes the sequence
                        // otherwise lock state unchanged
                    end else begin
                        unlocked <= 1'b0;       // wrong code locks the bank
                    end
                end
                // Writes to addresses >= 2 do not change lock state
            end
        end
    end

endmodule
