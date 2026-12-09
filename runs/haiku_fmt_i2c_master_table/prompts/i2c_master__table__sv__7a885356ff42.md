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

| Signal | Dir | Width | Description |
|---|---|---|---|
| clk | in | 1 | system clock; all logic is clocked on its rising edge |
| rst | in | 1 | synchronous reset, active high |
| cyc_i | in | 1 | register bus: cycle valid |
| stb_i | in | 1 | register bus: strobe; an access is in progress while cyc_i = 1 and stb_i = 1 |
| we_i | in | 1 | register bus: 1 = write, 0 = read |
| adr_i | in | 3 | register bus: register address |
| dat_i | in | 8 | register bus: write data |
| dat_o | out | 8 | register bus: read data |
| ack_o | out | 1 | register bus: acknowledge |
| inta_o | out | 1 | interrupt request |
| scl_i | in | 1 | level of the I2C clock line as seen on the bus |
| scl_o | out | 1 | this device's contribution to the clock line: 0 = pull the line low, 1 = release it |
| sda_i | in | 1 | level of the I2C data line as seen on the bus |
| sda_o | out | 1 | this device's contribution to the data line: 0 = pull the line low, 1 = release it |

**Open-drain lines**

| Property | Value |
|---|---|
| Line level | low if any device pulls it low; other devices can pull either line low at any time |
| scl_i / sda_i versus scl_o / sda_o | the input can be 0 while the corresponding output is 1 |
| scl_i, sda_i | change synchronously with clk and carry no glitches |

**Register bus**

| Item | Rule |
|---|---|
| Host | holds cyc_i, stb_i, adr_i, we_i, dat_i stable until the rising edge of clk at which it sees ack_o = 1, then drives cyc_i = 0 and stb_i = 0 for at least one cycle |
| ack_o | raised on the first rising edge of clk at which the module sees the access; 1 for exactly one cycle per access; 0 otherwise |
| dat_o | holds the read value while ack_o = 1 |
| Effect | every access takes effect exactly once |

**Register map**

| adr_i | Write | Read | Reset value |
|---|---|---|---|
| 0 | PRER[7:0] (prescale register, low byte) | PRER[7:0] | 0xFF |
| 1 | PRER[15:8] (prescale register, high byte) | PRER[15:8] | 0xFF |
| 2 | CTR (control register) | CTR | 0x00 |
| 3 | TXR (transmit register) | RXR (receive register) | — |
| 4 | CR (command register) | SR (status register) | SR = 0x00 |
| 5 to 7 | not used | not used | — |

**CTR bits**

| Bit | Name | Meaning |
|---|---|---|
| 7 | EN | 1 = core enabled |
| 6 | IEN | 1 = interrupt output enabled |
| 5:0 | — | the host writes 0 |

**CR bits (write only)**

| Bit | Name | Meaning |
|---|---|---|
| 7 | STA | generate a START condition (a repeated START if the core already holds the bus) |
| 6 | STO | generate a STOP condition |
| 5 | RD | read a byte from the slave |
| 4 | WR | write the byte in TXR to the slave |
| 3 | ACK | acknowledge bit the core sends after a read byte: 0 = pull the data line low (acknowledge), 1 = leave it released (not acknowledge) |
| 2:1 | — | written as 0 |
| 0 | IACK | 1 = clear IF; can be written on its own or together with a new command; not a command by itself |

**SR bits (read only)**

| Bit | Name | Meaning |
|---|---|---|
| 7 | RxACK | level of the data line during the ninth clock pulse of the last written byte; 0 = the slave acknowledged |
| 6 | BUSY | 1 from a START condition on the bus until the next STOP condition on the bus, whichever device generated them |
| 5 | AL | arbitration lost; stays 1 until a command with STA is written, which clears it |
| 4:2 | — | read as 0 |
| 1 | TIP | 1 from the write of a command that has RD or WR set until that command has completed, including its STOP if it has one |
| 0 | IF | set when a command completes and when arbitration is lost; cleared by a write to CR with IACK = 1 |

**Bus conditions and data format**

| Item | Definition |
|---|---|
| START condition | falling edge of the data line while the clock line is high |
| STOP condition | rising edge of the data line while the clock line is high |
| Bit transfer | one bit per clock pulse; the data line is stable while the clock line is high |
| Byte order | most significant bit first, 8 bits |
| Ninth clock pulse | acknowledge bit: data line low = acknowledge, released = not acknowledge |

**Command: steps carried out in this order after a write to CR with RD, WR or STO set (EN = 1)**

| Step | Condition | Action |
|---|---|---|
| 1 | STA = 1, bus not held by the core | generate a START condition |
| 1 | STA = 1, core already holds the bus from an earlier command | repeated START: first release the data line, then release the clock line, then generate the START condition |
| 2 | WR = 1 | send TXR, most significant bit first, one bit per clock pulse; then release the data line for a ninth clock pulse and store the level of the data line during that pulse in RxACK |
| 2 | RD = 1 | release the data line; receive 8 bits, most significant bit first, into RXR; then send the acknowledge bit in a ninth clock pulse (data line low if ACK = 0, released if ACK = 1) |
| 3 | STO = 1 | generate a STOP condition, then leave both lines released |
| 3 | STO = 0 | keep the clock line low and wait, for any length of time, for the next command |
| — | STO = 1, RD = 0, WR = 0 | generate only the STOP condition |

**Rules**

| Condition | Action |
|---|---|
| rst = 1 at a rising edge of clk | all registers and status bits take their reset values; both lines released |
| after reset, and while no transfer has been started | both lines released |
| write to CR with RD, WR or STO set while EN = 0 | ignored |
| write to CR with RD or WR set while EN = 1 | TIP ← 1; command starts |
| command completes | IF ← 1; TIP ← 0 |
| command with RD completes | RXR holds the received byte |
| write to CR with IACK = 1 | IF ← 0 |
| IF = 1 and IEN = 1 | inta_o = 1; otherwise inta_o = 0 |
| START condition seen on the bus | BUSY ← 1 |
| STOP condition seen on the bus | BUSY ← 0 |
| core has released sda_o to send a 1 (a data bit of a written byte, or its own not-acknowledge after a read) and sda_i = 0 while the clock line is high | arbitration lost |
| a STOP condition appears on the bus during a command and the core is not generating a STOP itself | arbitration lost |
| arbitration lost | release both lines within 4 clk cycles and do not drive them again until a new command is written; abandon the command (TIP ← 0); AL ← 1; IF ← 1 |
| write of a command with STA = 1 | AL ← 0 |

**Timing requirements (P = PRER + 1, in clk cycles)**

| Parameter | Value |
|---|---|
| Clock line low phase | at least P cycles, every low phase |
| Clock line high phase | at least P cycles, every high phase |
| Rising edge to next rising edge of the clock line, within one command, no slave stretching the clock | at least 4P and at most 6P + 4 cycles |
| Changes of sda_o, except for START and STOP conditions | only while the clock line is low, and at least P cycles before the core releases scl_o for the next high phase |
| START: both lines high before the data line falls | at least P cycles |
| START: clock line stays high after the data line falls | at least P cycles |
| STOP: data line low before the clock line rises | at least P cycles |
| STOP: clock line high before the data line rises | at least P cycles |
| Clock stretching (the clock line stays low after the core has released scl_o) | wait until scl_i = 1 and only then count the high phase, which must still last at least P cycles on the bus |
| Sampling of sda_i (received data bits and acknowledge bits) | while the clock line is high |
| TIP, RxACK, AL, BUSY reaching their final value when a command completes | at most 2 clk cycles after IF |
| inta_o following IF and IEN | at most 2 clk cycles |
| BUSY following the bus | at most 8 clk cycles |
| Lines released after arbitration is lost | within 4 clk cycles |

**Environment guarantees**

| Item | Guarantee |
|---|---|
| PRER | at least 3; changed only while EN = 0 |
| EN | cleared only while no command is in progress |
| Commands | RD and WR are never set together; STA is never set without RD or WR; a new command is never written while one is in progress |
| CTR bits 5:0, CR bits 2:1 | written as 0 |
| Slave data | a slave puts each data bit and its acknowledge bit on the data line within 1 clk cycle after the clock line falls and holds it until the clock line falls again |
| Clock stretching | a slave may hold the clock line low after the core has released scl_o |


# Language requirements

Write the module in synthesizable SystemVerilog: use `logic` for all internal signals, `always_ff @(posedge clk)` for sequential logic, `always_comb` for combinational logic, and `typedef enum logic [...]` for any state machine states. Use `typedef struct packed` where a grouped record is natural. Do not use `reg`, `wire` (except where a net is required), `always @*`, or integer-coded states.

# Module header (use verbatim)

```systemverilog
module i2c_master (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [2:0] adr_i,   // register address
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    input  logic       scl_i,   // I2C clock line as seen on the bus
    output logic       scl_o,   // 0 = this device pulls the clock line low, 1 = released
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o    // 0 = this device pulls the data line low, 1 = released
);
```

Write the complete module now.