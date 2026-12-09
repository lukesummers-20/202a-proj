<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design the module described by the following tables.

**Interface**

| Signal | Dir | Width | Domain | Description |
|---|---|---|---|---|
| clk | in | 1 | — | system clock, much faster than the I2C bus; all registers update on its rising edge |
| rst | in | 1 | clk | synchronous reset, active high |
| scl | in | 1 | async | I2C clock line, driven by the master; this device never drives it |
| sda_i | in | 1 | async | I2C data line (open-drain) as seen on the bus |
| sda_o | out | 1 | clk | this device's contribution to the data line: 0 = pull the line low, 1 = release the line |
| reg0_o … reg3_o | out | 8 each | clk | contents of registers 0 … 3 |
| reg4_i … reg7_i | in | 8 each | clk | values returned when registers 4 … 7 are read |

**Register map (selected by the 8-bit register pointer)**

| Register address | Access over I2C | Read value | Effect of a write |
|---|---|---|---|
| 0 … 3 | read/write | stored value | value is stored and drives reg0_o … reg3_o |
| 4 … 7 | read-only | current value of reg4_i … reg7_i | none (byte is acknowledged, pointer advances) |
| 8 … 255 | — | 0x00 | none (byte is acknowledged, pointer advances) |

**I2C bus format**

| Element | Definition |
|---|---|
| START condition | falling edge of the data line while scl is high |
| STOP condition | rising edge of the data line while scl is high |
| Other data-line changes | only while scl is low |
| Byte | 8 bits, most significant bit first, one bit per scl pulse, each bit valid while scl is high |
| Acknowledge bit | 9th scl pulse after every byte; the receiver of the byte pulls the data line low to acknowledge, leaves it released to not acknowledge |
| Address byte | first byte after a START, sent by the master: bits 7…1 = 7-bit device address, bit 0 = direction (0 = write, 1 = read) |
| Device address of this device | 0x3C |

**Rules**

| Rule | Condition | Action |
|---|---|---|
| R1 | START condition, at any time (also in the middle of a transfer) | begin a new transfer; the next byte is an address byte |
| R2 | address byte with device address = 0x3C | acknowledge it; direction bit 0 → write transfer, 1 → read transfer |
| R3 | address byte with any other device address | do not acknowledge; keep sda_o = 1 and ignore everything on the bus until the next START |
| R4 | write transfer, first byte after the address byte | acknowledge; pointer ← byte |
| R5 | write transfer, every further byte | acknowledge; write the byte to the register selected by the pointer (see register map); then pointer ← pointer + 1, wrapping from 255 to 0 |
| R6 | read transfer, after acknowledging the address byte | send the register selected by the pointer (see register map), MSB first; then pointer ← pointer + 1, wrapping from 255 to 0 |
| R7 | read transfer, master acknowledges the byte | send the next byte as in R6 |
| R8 | read transfer, master does not acknowledge the byte | release the data line (sda_o = 1) and send nothing more until the next START |
| R9 | STOP condition, repeated START, start of a transfer in either direction | pointer keeps its value (it is changed only by R4, R5 and R6); a read transfer continues from wherever the previous transfer left the pointer |
| R10 | rst = 1 at a rising edge of clk | abandon any transfer in progress; sda_o ← 1 |

**Timing requirements**

| Parameter | Value |
|---|---|
| When sda_o may change | only while scl is low |
| sda_o after each falling edge of scl | at its new value within 30 clk cycles |
| Acknowledge bit / data bit driven by this device | correct value on sda_o before scl rises, held for as long as scl is high |
| After an acknowledge bit, and after the last bit of a byte this device has sent | sda_o released (1) during the following low phase of scl |
| reg0_o … reg3_o after a write to registers 0 … 3 | new value no later than the falling edge of scl that ends the acknowledge bit of that byte |
| Glitch filter on scl and sda_i | a pulse on either input lasting 4 clk cycles or fewer must be ignored (not taken as a clock edge, a START or a STOP) |
| sda_o after reset | 1 |

**Environment guarantees (in clk cycles)**

| Parameter | Value |
|---|---|
| scl low phase | at least 60 |
| scl high phase | at least 60 |
| Master changes the data line | no earlier than 30 after a falling edge of scl and no later than 30 before the next rising edge |
| Data line stable before and after the edge that forms a START or STOP | at least 60 |
| scl and sda_i relative to clk | not synchronous; may carry glitches |
| After reset | master keeps both lines released for at least 60 before it starts a transfer |

**Unspecified behaviour**

| Item | Status |
|---|---|
| Contents of registers 0 … 3 after reset, until written over the bus | unspecified |
| Value of the pointer after reset, until written over the bus | unspecified |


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