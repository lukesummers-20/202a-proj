module i2c_master (
    input  wire        clk,     // system clock
    input  wire        rst,     // active-high synchronous reset
    input  wire        cyc_i,   // bus cycle valid
    input  wire        stb_i,   // bus strobe
    input  wire        we_i,    // 1 = write, 0 = read
    input  wire  [2:0] adr_i,   // register address
    input  wire  [7:0] dat_i,   // write data
    output wire  [7:0] dat_o,   // read data
    output wire        ack_o,   // bus acknowledge
    output wire        inta_o,  // interrupt request
    input  wire        scl_i,   // I2C clock line as seen on the bus
    output wire        scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  wire        sda_i,   // I2C data line as seen on the bus
    output wire        sda_o    // 0 = this device pulls the data line low, 1 = released
);
