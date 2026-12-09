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
