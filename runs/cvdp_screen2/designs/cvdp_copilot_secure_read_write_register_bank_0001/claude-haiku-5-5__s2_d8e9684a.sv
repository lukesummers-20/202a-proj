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

    // Lock state and unlock-sequence tracking
    logic unlocked_q;   // 1 = bank unlocked
    logic seq_q;        // 1 = previous operation was a valid write of code0 to address 0

    // Register storage (addresses 2 and above; no reset required)
    logic [p_data_width-1:0] mem [2**p_address_width];

    // Control/state logic with asynchronous active-low reset
    always_ff @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            unlocked_q <= 1'b0;
            seq_q      <= 1'b0;
            o_data_out <= '0;
        end else begin
            // Default: any operation cancels a partially completed sequence
            seq_q      <= 1'b0;
            o_data_out <= '0;

            if (i_read_write_enable) begin
                // Read operation: lock state never changes
                if (unlocked_q && (i_addr > 2'd1)) begin
                    o_data_out <= mem[i_addr];
                end
            end else begin
                // Write operation
                if (i_addr == 0) begin
                    if (i_data_in == p_unlock_code_0) begin
                        seq_q <= 1'b1;          // start a new sequence, lock state unchanged
                    end else begin
                        unlocked_q <= 1'b0;     // wrong code locks the bank
                    end
                end else if (i_addr == 1) begin
                    if (i_data_in == p_unlock_code_1) begin
                        if (seq_q) begin
                            unlocked_q <= 1'b1; // completed unlock sequence
                        end
                        // otherwise lock state unchanged
                    end else begin
                        unlocked_q <= 1'b0;     // wrong code locks the bank
                    end
                end
                // Writes to addresses >= 2 do not change the lock state
            end
        end
    end

    // Register storage write port (no reset)
    always_ff @(posedge i_capture_pulse) begin
        if (!i_read_write_enable && (i_addr > 2'd1) && unlocked_q) begin
            mem[i_addr] <= i_data_in;
        end
    end

endmodule
