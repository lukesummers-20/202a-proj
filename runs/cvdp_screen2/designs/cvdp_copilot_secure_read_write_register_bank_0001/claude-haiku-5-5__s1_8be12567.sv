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
    logic pend_q;       // 1 = code_0 was written to address 0 on the previous edge

    // Register storage for addresses 2 and above
    logic [p_data_width-1:0] mem [0:(2**p_address_width)-1];

    logic is_write;
    logic is_hi_addr;
    logic is_addr0;
    logic is_addr1;

    always_comb begin
        is_write   = ~i_read_write_enable;
        is_hi_addr = (i_addr > 1);
        is_addr0   = (i_addr == 0);
        is_addr1   = (i_addr == 1);
    end

    // Control: lock state, unlock sequence, and registered output
    always_ff @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            unlocked_q <= 1'b0;
            pend_q     <= 1'b0;
            o_data_out <= '0;
        end else begin
            o_data_out <= '0;
            pend_q     <= 1'b0;

            if (is_write) begin
                if (is_addr0) begin
                    if (i_data_in == p_data_width'(p_unlock_code_0))
                        pend_q <= 1'b1;          // starts a new sequence, lock state unchanged
                    else
                        unlocked_q <= 1'b0;      // wrong code locks the bank
                end else if (is_addr1) begin
                    if (i_data_in == p_data_width'(p_unlock_code_1)) begin
                        if (pend_q)
                            unlocked_q <= 1'b1;  // completes the sequence
                    end else begin
                        unlocked_q <= 1'b0;      // wrong code locks the bank
                    end
                end
                // writes to addresses >= 2 never change lock state
            end else begin
                // reads: output data only for unlocked read of address >= 2
                if (unlocked_q && is_hi_addr)
                    o_data_out <= mem[i_addr];
            end
        end
    end

    // Storage: written only on a write to address >= 2 while unlocked
    always_ff @(posedge i_capture_pulse) begin
        if (is_write && is_hi_addr && unlocked_q)
            mem[i_addr] <= i_data_in;
    end

endmodule
