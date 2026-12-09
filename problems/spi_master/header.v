module spi_master (
    input  wire        clk_i,   // system clock
    input  wire        rst_i,   // active-LOW asynchronous reset
    input  wire        cyc_i,   // bus cycle valid
    input  wire        stb_i,   // bus strobe
    input  wire  [1:0] adr_i,   // register address
    input  wire        we_i,    // 1 = write, 0 = read
    input  wire  [7:0] dat_i,   // write data
    output wire  [7:0] dat_o,   // read data
    output wire        ack_o,   // bus acknowledge
    output wire        inta_o,  // interrupt request
    output wire        sck_o,   // SPI clock
    output wire        mosi_o,  // SPI data out (master out, slave in)
    input  wire        miso_i   // SPI data in (master in, slave out)
);
