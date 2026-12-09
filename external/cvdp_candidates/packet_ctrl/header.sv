module packet_controller (
    input  logic       clk,             // clock
    input  logic       rst,             // active-high asynchronous reset
    input  logic       rx_valid_i,      // 1 for one cycle per received byte
    input  logic [7:0] rx_data_8_i,     // received byte, valid when rx_valid_i = 1
    input  logic       tx_done_tick_i,  // 1 for one cycle when the current response byte has been sent
    output logic       tx_start_o,      // 1 while a response is being transmitted (registered)
    output logic [7:0] tx_data_8_o      // current response byte (registered)
);
