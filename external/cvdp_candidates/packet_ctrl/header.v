module packet_controller (
    input  wire       clk,             // clock
    input  wire       rst,             // active-high asynchronous reset
    input  wire       rx_valid_i,      // 1 for one cycle per received byte
    input  wire [7:0] rx_data_8_i,     // received byte, valid when rx_valid_i = 1
    input  wire       tx_done_tick_i,  // 1 for one cycle when the current response byte has been sent
    output reg        tx_start_o,      // 1 while a response is being transmitted (registered)
    output reg  [7:0] tx_data_8_o      // current response byte (registered)
);
