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
    logic pending_q;    // 1 = code0 was written to address 0 on the previous edge

    // Address decode
    logic addr_is_0;
    logic addr_is_1;
    logic addr_hi;      // address >= 2
    logic is_write;

    // Register storage (addresses 2 and above)
    logic [p_data_width-1:0] mem [0:(2**p_address_width)-1];

    always_comb begin
        addr_is_0 = (i_addr == p_address_width'(0));
        addr_is_1 = (i_addr == p_address_width'(1));
        addr_hi   = (i_addr >= p_address_width'(2));
        is_write  = ~i_read_write_enable;
    end

    // Control state and output register
    always_ff @(posedge i_capture_pulse or negedge i_rst_n) begin
        if (!i_rst_n) begin
            unlocked_q <= 1'b0;
            pending_q  <= 1'b0;
            o_data_out <= '0;
        end else begin
            // Default: any operation cancels a pending unlock sequence
            pending_q <= 1'b0;

            if (is_write) begin
                o_data_out <= '0;
                if (addr_is_0) begin
                    if (i_data_in == p_data_width'(p_unlock_code_0))
                        pending_q <= 1'b1;
                    else
                        unlocked_q <= 1'b0;
                end else if (addr_is_1) begin
                    if (i_data_in == p_data_width'(p_unlock_code_1)) begin
                        if (pending_q)
                            unlocked_q <= 1'b1;
                        // otherwise lock state unchanged
                    end else begin
                        unlocked_q <= 1'b0;
                    end
                end
                // writes to addr >= 2 never change lock state
            end else begin
                if (addr_hi && unlocked_q)
                    o_data_out <= mem[i_addr];
                else
                    o_data_out <= '0;
            end
        end
    end

    // Data storage (no reset required)
    always_ff @(posedge i_capture_pulse) begin
        if (is_write && addr_hi && unlocked_q)
            mem[i_addr] <= i_data_in;
    end

endmodule
