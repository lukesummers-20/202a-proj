<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design an I2C slave device that gives an I2C master access to eight 8-bit registers. The module runs on a system clock `clk` that is much faster than the I2C bus and has an active-high synchronous reset `rst`. The I2C clock line is the input `scl`. The I2C data line is open-drain and is split into two pins: the input `sda_i` is the level of the line as seen on the bus, and the output `sda_o` is this device's contribution to the line, where 0 means the device pulls the line low and 1 means the device releases it. The device never drives `scl`. Registers 0 to 3 are read/write and their contents drive the outputs `reg0_o` to `reg3_o`; registers 4 to 7 are read-only and return the current values of the inputs `reg4_i` to `reg7_i`.

The bus follows the standard I2C rules. A START condition is a falling edge of the data line while `scl` is high, and a STOP condition is a rising edge of the data line while `scl` is high; all other changes of the data line happen while `scl` is low. Data is transferred in bytes of eight bits, most significant bit first, one bit per `scl` pulse, and each bit is valid while `scl` is high. Every byte is followed by a ninth `scl` pulse for the acknowledge bit, during which the receiver of the byte pulls the data line low to acknowledge it or leaves it released to not acknowledge it. The first byte after a START is sent by the master and holds a 7-bit device address in bits 7 to 1 and the direction in bit 0, where 0 is a write and 1 is a read. This device has the device address 0x3C. It acknowledges the address byte only if the address is 0x3C; after any other address it does not acknowledge, keeps `sda_o` at 1, and ignores everything on the bus until the next START. A START received at any time, including in the middle of a transfer, begins a new transfer with a new address byte.

The device keeps an 8-bit register pointer. In a write transfer the first byte after the address byte is stored in the pointer. Each further byte is written to the register selected by the pointer, after which the pointer is increased by 1, wrapping from 255 to 0. The device acknowledges every byte of a write transfer. A write to registers 0 to 3 changes the register and its output; the output must have the new value no later than the falling edge of `scl` that ends the acknowledge bit of that byte. A write to registers 4 to 255 is acknowledged, advances the pointer, and has no other effect. In a read transfer the device sends, after acknowledging the address byte, the contents of the register selected by the pointer and then increases the pointer by 1, wrapping from 255 to 0. Registers 8 to 255 read as 0x00. After each byte the master answers with the acknowledge bit: if the master acknowledges, the device sends the next byte in the same way; if the master does not acknowledge, the device releases the data line and sends nothing more until the next START. The pointer is changed only by the pointer byte of a write transfer and by the increment after each byte written or read; it keeps its value across STOP conditions, repeated STARTs and transfers in either direction, so a read transfer continues from wherever the previous transfer left the pointer.

The device changes `sda_o` only while `scl` is low. When it acknowledges a byte or sends a data bit, `sda_o` has the correct value before `scl` rises and keeps it for as long as `scl` is high; after an acknowledge bit, and after the last bit of a byte it has sent, it releases the line during the following low phase of `scl`. The master guarantees the following timing, measured in `clk` cycles: `scl` is low for at least 60 cycles and high for at least 60 cycles; the master changes the data line no earlier than 30 cycles after a falling edge of `scl` and no later than 30 cycles before the next rising edge; and the data line is stable for at least 60 cycles before and after the edge that forms a START or STOP. The device must therefore have `sda_o` at its new value within 30 `clk` cycles of each falling edge of `scl`. The inputs `scl` and `sda_i` are not synchronous to `clk` and may carry glitches: a pulse on either input that lasts 4 `clk` cycles or fewer must be ignored, so that it is not taken as a clock edge, a START or a STOP.

When `rst` is 1 at a rising edge of `clk` the device abandons any transfer in progress and releases the data line, so `sda_o` is 1 after reset. The master keeps both lines released for at least 60 `clk` cycles after reset before it starts a transfer. The contents of registers 0 to 3 and of the pointer after reset are unspecified until they are written over the bus.


# Language requirements

Write the module in synthesizable SystemVerilog: use `logic` for all internal signals, `always_ff @(posedge clk)` for sequential logic, `always_comb` for combinational logic, and `typedef enum logic [...]` for any state machine states. Use `typedef struct packed` where a grouped record is natural. Do not use `reg`, `wire` (except where a net is required), `always @*`, or integer-coded states.

# Module header (use verbatim)

```systemverilog
module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);
```

Write the complete module now.