module uart_fifo (
    input  wire        clk,        // system clock
    input  wire        rst,        // active-high synchronous reset
    input  wire        rxd_i,      // serial data in (idle 1)
    output wire        txd_o,      // serial data out (idle 1)
    input  wire        cts_i,      // 1 = do not start a new transmit frame
    output wire        rts_o,      // 1 = receive FIFO is full
    input  wire  [7:0] tx_data_i,  // byte to transmit
    input  wire        tx_wr_i,    // write tx_data_i into the transmit FIFO
    output wire        tx_full_o,  // transmit FIFO is full
    output wire  [7:0] rx_data_o,  // oldest received byte
    input  wire        rx_rd_i,    // remove the oldest received byte
    output wire        rx_empty_o  // receive FIFO is empty
);
