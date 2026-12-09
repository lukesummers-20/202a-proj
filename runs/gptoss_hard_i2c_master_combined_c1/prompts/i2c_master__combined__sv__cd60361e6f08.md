<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

## Prose description

Design an I2C bus master that a host controls through registers on a simple synchronous bus. All logic is clocked on the rising edge of `clk`, and `rst` is an active-high synchronous reset. The two I2C lines are open-drain and each is split into two pins: `scl_i` and `sda_i` are the levels of the clock and data lines as seen on the bus, and `scl_o` and `sda_o` are this device's contribution, where 0 means the device pulls the line low and 1 means it releases the line. Other devices can pull either line low at any time, so the level on `scl_i` or `sda_i` can be 0 while the corresponding output is 1.

A register access is in progress while `cyc_i` and `stb_i` are both 1; `adr_i` selects the register, `we_i` is 1 for a write and 0 for a read, and `dat_i` carries the write data. The host holds these signals stable until the rising edge of `clk` at which it sees `ack_o` at 1, and then drives `cyc_i` and `stb_i` to 0 for at least one cycle. The module raises `ack_o` on the first rising edge at which it sees the access, `ack_o` is 1 for exactly one cycle per access and 0 otherwise, `dat_o` holds the read value while `ack_o` is 1, and every access takes effect exactly once.

Addresses 0 and 1 are the low and high bytes of the 16-bit prescale register PRER, readable and writable, with reset value 0xFFFF. Address 2 is the control register CTR, readable and writable, with reset value 0x00: bit 7 is EN, which enables the core, and bit 6 is IEN, which enables the interrupt output; the host writes the other bits as 0. A write to address 3 loads the transmit register TXR and a read of address 3 returns the receive register RXR. A write to address 4 goes to the command register CR and a read of address 4 returns the status register SR. Addresses 5 to 7 are not used. In CR, bit 7 is STA, bit 6 is STO, bit 5 is RD, bit 4 is WR, bit 3 is ACK and bit 0 is IACK; the other bits are written as 0. In SR, bit 7 is RxACK, bit 6 is BUSY, bit 5 is AL, bit 1 is TIP, bit 0 is IF, and bits 4 to 2 read as 0. SR reads 0x00 after reset.

A write to CR with RD, WR or STO set starts a command; while EN is 0 such a write is ignored. A command is carried out in this order. If STA is set, the core first generates a START condition, which is a falling edge of the data line while the clock line is high; if the core already holds the bus from an earlier command, this is a repeated START, for which it first releases the data line and then the clock line. If WR is set, the core sends the byte in TXR, most significant bit first, one bit per clock pulse, and then releases the data line for a ninth clock pulse and stores the level of the data line during that pulse in RxACK, so RxACK is 0 when the slave acknowledged the byte. If RD is set instead, the core releases the data line, receives eight bits, most significant bit first, into RXR, and then sends the acknowledge bit in a ninth clock pulse: it pulls the data line low if the ACK bit of the command is 0 and leaves it released if the ACK bit is 1. If STO is set, the core finally generates a STOP condition, which is a rising edge of the data line while the clock line is high, and then leaves both lines released. A command with STO alone generates only the STOP condition. The host never sets RD and WR together, never sets STA without RD or WR, and never writes a new command while one is in progress. When a command without STO has completed, the core keeps the clock line low and waits, for any length of time, for the next command. After reset, and while no transfer has been started, both lines are released.

TIP is 1 from the write of a command that has RD or WR set until that command has completed, including its STOP if it has one. IF is set when a command completes and when arbitration is lost, and it is cleared by a write to CR with IACK set to 1; IACK can be written on its own or together with a new command, and it is not a command by itself. The output `inta_o` is 1 when IF and IEN are both 1 and 0 otherwise. BUSY is 1 from a START condition on the bus until the next STOP condition on the bus, whichever device generated them. RXR holds the received byte once a command with RD has completed. The bits TIP, RxACK, AL and BUSY may take up to 2 clock cycles longer than IF to reach their final value when a command completes, `inta_o` may follow IF and IEN with a delay of up to 2 cycles, and BUSY may follow the bus with a delay of up to 8 cycles.

The bus timing is derived from PRER. Let P be PRER + 1, measured in `clk` cycles; the host guarantees that PRER is at least 3 and changes PRER only while EN is 0. Every low phase and every high phase of the clock line lasts at least P cycles. Within one command, as long as no slave stretches the clock, the time from one rising edge of the clock line to the next is at least 4P and at most 6P + 4 cycles. Except for START and STOP conditions the core changes `sda_o` only while the clock line is low, and at least P cycles before it releases `scl_o` for the next high phase. For a START, both lines have been high for at least P cycles before the data line falls, and the clock line stays high for at least P cycles after it. For a STOP, the data line is low at least P cycles before the clock line rises, and the clock line has been high for at least P cycles before the data line rises. A slave may stretch the clock by holding the clock line low after the core has released `scl_o`: the core must wait until `scl_i` is high and only then count the high phase, which must still last at least P cycles on the bus. A slave puts each data bit and its acknowledge bit on the data line within 1 cycle after the clock line falls and holds it until the clock line falls again, so the core must sample `sda_i` while the clock line is high. The inputs `scl_i` and `sda_i` change synchronously with `clk` and carry no glitches.

The core detects that it has lost arbitration in two cases. The first is when it has released `sda_o` to send a 1, either as a data bit of a written byte or as its own not-acknowledge after a read, and `sda_i` is 0 while the clock line is high. The second is when a STOP condition appears on the bus during a command and the core is not generating a STOP itself. When arbitration is lost the core releases both lines within 4 cycles and does not drive them again until a new command is written, abandons the command so that TIP becomes 0, and sets AL and IF. AL stays 1 until a command with STA is written, which clears it. The host clears EN only while no command is in progress. Reset puts all registers and status bits at their reset values and releases both lines.


## Table description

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


## Wave description

Design the module whose behavior is shown by the following diagrams (WaveDrom notation). `scl_o` and `sda_o` are this device's contribution to the open-drain I2C clock and data lines (0 = pull the line low, 1 = release it); `scl_i` and `sda_i` are the resulting line levels, which other devices can also pull low at any time. In Diagrams 1, 14 and 16 each column is one `clk` cycle: inputs are sampled at the rising edge that ends the column and outputs change just after it. In all other waveforms `clk` is not drawn and each column is one phase lasting at least P = PRER + 1 `clk` cycles; rows that are not ports (`host write`, `slave SDA`, the status bits of SR) show what the host writes, what another device drives, and what the host would read.

**Diagram 1 — register bus: a write to address 3 (TXR), then a read of address 4 (SR). Addresses: 0 = PRER low byte, 1 = PRER high byte (16-bit prescale register, read/write, reset 0xFFFF), 2 = CTR (read/write, reset 0x00), 3 = write TXR (transmit register) / read RXR (receive register), 4 = write CR (command register) / read SR (status register, reads 0x00 after reset), 5 to 7 = not used**

```wavedrom
{ "signal": [
  {"name": "clk", "wave": "p........."},
  {"name": "cyc_i", "wave": "01.0.1.0.."},
  {"name": "stb_i", "wave": "01.0.1.0.."},
  {"name": "we_i", "wave": "x1.x.0.x.."},
  {"name": "adr_i", "wave": "x=.x.=.x..", "data": ["3", "4"]},
  {"name": "dat_i", "wave": "x=.x......", "data": ["0xA2"]},
  {},
  {"name": "ack_o", "wave": "0.10..10.."},
  {"name": "dat_o", "wave": "x.....=x..", "data": ["SR"]}
],
  "head": { "text": "An access is in progress while cyc_i = stb_i = 1. The host holds its signals until the rising edge at which it sees ack_o = 1, then drives cyc_i = stb_i = 0 for at least one cycle. ack_o rises on the first rising edge at which the access is seen, is 1 for exactly one cycle per access and 0 otherwise; dat_o holds the read value while ack_o = 1; every access takes effect exactly once." }
}
```

**Diagram 2 — CTR (address 2, read/write, reset 0x00): EN = 1 enables the core, IEN = 1 enables the interrupt output; the host writes the other bits as 0. The host changes PRER only while EN = 0, PRER is at least 3, and the host clears EN only while no command is in progress**

```wavedrom
{"reg": [{"name": "0", "bits": 6, "type": 1}, {"name": "IEN", "bits": 1}, {"name": "EN", "bits": 1}], "config": {"bits": 8}}
```

**Diagram 3 — CR (write to address 4). A write with RD, WR or STO set starts a command; while EN = 0 such a write is ignored. ACK is the acknowledge bit the core sends after a read byte (0 = pull the data line low, 1 = leave it released). IACK = 1 clears IF; it can be written on its own or together with a new command and is not a command by itself. The host never sets RD and WR together, never sets STA without RD or WR, and never writes a new command while one is in progress**

```wavedrom
{"reg": [{"name": "IACK", "bits": 1}, {"name": "0", "bits": 2, "type": 1}, {"name": "ACK", "bits": 1}, {"name": "WR", "bits": 1}, {"name": "RD", "bits": 1}, {"name": "STO", "bits": 1}, {"name": "STA", "bits": 1}], "config": {"bits": 8}}
```

**Diagram 4 — SR (read of address 4, 0x00 after reset); bits 4 to 2 read as 0**

```wavedrom
{"reg": [{"name": "IF", "bits": 1}, {"name": "TIP", "bits": 1}, {"name": "0", "bits": 3, "type": 1}, {"name": "AL", "bits": 1}, {"name": "BUSY", "bits": 1}, {"name": "RxACK", "bits": 1}], "config": {"bits": 8}}
```

**Diagram 5 — command STA + WR with TXR = 0xA2, acknowledged by the slave. Order within a command: START (if STA), then the byte, then the ninth clock pulse, then STOP (if STO). A written byte goes out most significant bit first, one bit per clock pulse; the core then releases the data line for a ninth pulse and stores the level of the data line during that pulse in RxACK (0 = acknowledged). With no STO the core keeps the clock line low and waits, for any length of time, for the next command**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x......................................................", "data": ["CR ← 0x90 (STA, WR); TXR = 0xA2"]},
  {"name": "scl_o", "wave": "1.....0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0....."},
  {"name": "sda_o", "wave": "1...0...1....0....1....0..............1....0....1........"},
  {"name": "slave SDA", "wave": "1.............................................0....1....."},
  {"name": "scl_i (clock line)", "wave": "1.....0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0....."},
  {"name": "sda_i (data line)", "wave": "1...0...1....0....1....0..............1....0.......1....."},
  {"name": "", "wave": "x.4.....3....3....3....3....3....3....3....3....6....x...", "data": ["START", "bit 7 = 1", "bit 6 = 0", "bit 5 = 1", "bit 4 = 0", "bit 3 = 0", "bit 2 = 0", "bit 1 = 1", "bit 0 = 0", "ACK from slave"]},
  {},
  {"name": "TIP", "wave": "01.................................................0....."},
  {"name": "IF", "wave": "0..................................................1....."},
  {"name": "RxACK", "wave": "0........................................................"},
  {"name": "BUSY", "wave": "0...1...................................................."}
],
  "head": { "text": "Timing, P = PRER + 1 clk cycles: every low phase and every high phase of the clock line lasts at least P cycles; within one command, with no clock stretching, one clock-line rising edge to the next is at least 4P and at most 6P + 4 cycles. Except for START and STOP, sda_o changes only while the clock line is low and at least P cycles before scl_o is released for the next high phase. START: both lines high at least P cycles before the data line falls, and the clock line stays high at least P cycles after it. TIP is 1 from the write of a command with RD or WR until that command has completed; IF is set when a command completes; TIP, RxACK, AL and BUSY may settle up to 2 clk cycles after IF. BUSY is 1 from a START on the bus to the next STOP on the bus, whichever device generated them, and may follow the bus by up to 8 clk cycles." }
}
```

**Diagram 6 — command WR + STO with TXR = 0x0F while the core holds the bus; the slave does not acknowledge, so RxACK = 1. After the STOP both lines stay released. TIP covers the whole command including its STOP**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x...................................................", "data": ["CR ← 0x51 (STO, WR, IACK); TXR = 0x0F"]},
  {"name": "scl_o", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1....."},
  {"name": "sda_o", "wave": "1.0...................1........................0..1..."},
  {"name": "slave SDA", "wave": "1....................................................."},
  {"name": "scl_i (clock line)", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1....."},
  {"name": "sda_i (data line)", "wave": "1.0...................1........................0..1..."},
  {"name": "", "wave": "x.3....3....3....3....3....3....3....3....6....4...xx.", "data": ["bit 7 = 0", "bit 6 = 0", "bit 5 = 0", "bit 4 = 0", "bit 3 = 1", "bit 2 = 1", "bit 1 = 1", "bit 0 = 1", "no ACK", "STOP"]},
  {},
  {"name": "TIP", "wave": "01................................................0..."},
  {"name": "IF", "wave": "0.................................................1..."},
  {"name": "RxACK", "wave": "0............................................1........"},
  {"name": "BUSY", "wave": "1.................................................0..."}
],
  "head": { "text": "STOP: the data line is low at least P cycles before the clock line rises, and the clock line has been high at least P cycles before the data line rises." }
}
```

**Diagram 7 — command RD with ACK = 0: the slave sends 0xC5. The core releases the data line, receives 8 bits, most significant bit first, into RXR, then pulls the data line low in the ninth clock pulse (acknowledge). RXR holds the received byte once the command has completed**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x...............................................", "data": ["CR ← 0x21 (RD, IACK), ACK = 0"]},
  {"name": "scl_o", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0...."},
  {"name": "sda_o", "wave": "1.........................................0......."},
  {"name": "slave SDA", "wave": "1.........0..............1....0....1.............."},
  {"name": "scl_i (clock line)", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0...."},
  {"name": "sda_i (data line)", "wave": "1.........0..............1....0....1......0......."},
  {"name": "", "wave": "x.4....4....4....4....4....4....4....4....3....x..", "data": ["bit 7 = 1", "bit 6 = 1", "bit 5 = 0", "bit 4 = 0", "bit 3 = 0", "bit 2 = 1", "bit 1 = 0", "bit 0 = 1", "core: ACK"]},
  {},
  {"name": "TIP", "wave": "01...........................................0...."},
  {"name": "IF", "wave": "0............................................1...."},
  {"name": "BUSY", "wave": "1................................................."},
  {"name": "RXR", "wave": "=............................................=....", "data": ["previous", "0xC5"]}
],
  "head": { "text": "A slave puts each data bit and its acknowledge bit on the data line within 1 clk cycle after the clock line falls and holds it until the clock line falls again; the core samples sda_i while the clock line is high. scl_i and sda_i change synchronously with clk and carry no glitches." }
}
```

**Diagram 8 — command RD + STO with ACK = 1: the slave sends 0x3A; the core leaves the data line released in the ninth clock pulse (not acknowledge), then generates the STOP**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x...................................................", "data": ["CR ← 0x69 (STO, RD, ACK = 1, IACK)"]},
  {"name": "scl_o", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1....."},
  {"name": "sda_o", "wave": "1..............................................0..1..."},
  {"name": "slave SDA", "wave": "0.........1..............0....1....0....1............."},
  {"name": "scl_i (clock line)", "wave": "0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1....."},
  {"name": "sda_i (data line)", "wave": "0.........1..............0....1....0....1......0..1..."},
  {"name": "", "wave": "x.4....4....4....4....4....4....4....4....3....4...xx.", "data": ["bit 7 = 0", "bit 6 = 0", "bit 5 = 1", "bit 4 = 1", "bit 3 = 1", "bit 2 = 0", "bit 1 = 1", "bit 0 = 0", "core: no ACK", "STOP"]},
  {},
  {"name": "TIP", "wave": "01................................................0..."},
  {"name": "IF", "wave": "0.................................................1..."},
  {"name": "BUSY", "wave": "1.................................................0..."},
  {"name": "RXR", "wave": "=.................................................=...", "data": ["previous", "0x3A"]}
]}
```

**Diagram 9 — repeated START: command STA + WR written while the core already holds the bus (clock line low). The core first releases the data line, then the clock line, then generates the START and sends TXR = 0xA3**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x....................................................", "data": ["CR ← 0x91 (STA, WR, IACK); TXR = 0xA3"]},
  {"name": "scl_o", "wave": "0..1..0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..."},
  {"name": "sda_o", "wave": "1...0...1....0....1....0..............1................"},
  {"name": "slave SDA", "wave": "1.............................................0....1..."},
  {"name": "scl_i (clock line)", "wave": "0..1..0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..1.0..."},
  {"name": "sda_i (data line)", "wave": "1...0...1....0....1....0..............1.......0....1..."},
  {"name": "", "wave": "x.4.....3....3....3....3....3....3....3....3....6....x.", "data": ["repeated START", "bit 7 = 1", "bit 6 = 0", "bit 5 = 1", "bit 4 = 0", "bit 3 = 0", "bit 2 = 0", "bit 1 = 1", "bit 0 = 1", "ACK from slave"]},
  {},
  {"name": "TIP", "wave": "01.................................................0..."},
  {"name": "IF", "wave": "0..................................................1..."},
  {"name": "RxACK", "wave": "0......................................................"},
  {"name": "BUSY", "wave": "1......................................................"}
]}
```

**Diagram 10 — command STO alone: only the STOP condition is generated; IF is set when it has completed**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x......", "data": ["CR ← 0x41 (STO, IACK)"]},
  {"name": "scl_o", "wave": "0..1....."},
  {"name": "sda_o", "wave": "1.0..1..."},
  {"name": "slave SDA", "wave": "1........"},
  {"name": "scl_i (clock line)", "wave": "0..1....."},
  {"name": "sda_i (data line)", "wave": "1.0..1..."},
  {"name": "", "wave": "x.4...xx.", "data": ["STOP"]},
  {},
  {"name": "IF", "wave": "0....1..."},
  {"name": "BUSY", "wave": "1....0..."}
]}
```

**Diagram 11 — clock stretching during a written byte that begins 1, 0, 1: a slave holds the clock line low after the core has released `scl_o`. The core waits until `scl_i` is high and only then counts the high phase, which must still last at least P cycles on the bus. A slave may do this on any clock pulse, for any length of time**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x................."},
  {"name": "scl_o", "wave": "01.0..1....0..1.0."},
  {"name": "sda_o", "wave": "1....0.......1...."},
  {"name": "slave SDA", "wave": "1................."},
  {"name": "slave SCL", "wave": "1..0.....1........"},
  {"name": "scl_i (clock line)", "wave": "01.0.....1.0..1.0."},
  {"name": "sda_i (data line)", "wave": "1....0.......1...."},
  {"name": "", "wave": "3....3.......3....", "data": ["bit 7 = 1", "bit 6 = 0", "bit 5 = 1"]},
  {},
  {"name": "TIP", "wave": "1................."}
],
  "head": { "text": "bit 6: scl_o is released but the clock line stays low while the slave holds it; the high phase is counted from the actual rising edge of scl_i." }
}
```

**Diagram 12 — arbitration lost, first case: the core has released `sda_o` to send a 1 (a data bit of a written byte, or its own not-acknowledge after a read) and `sda_i` is 0 while the clock line is high. The core releases both lines within 4 clk cycles and does not drive them again until a new command is written, abandons the command (TIP = 0), and sets AL and IF. AL stays 1 until a command with STA is written, which clears it**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x...........5x......", "data": ["CR ← 0x11 (WR, IACK); TXR = 0xFF", "CR ← 0x91 (STA, WR, IACK)"]},
  {"name": "scl_o", "wave": "0..1.0..1..........0.."},
  {"name": "sda_o", "wave": "1................0...."},
  {"name": "other device SDA", "wave": "1....0......1........."},
  {"name": "scl_i (clock line)", "wave": "0..1.0..1..........0.."},
  {"name": "sda_i (data line)", "wave": "1....0......1....0...."},
  {"name": "", "wave": "x.3....9.9..4x.4.....3", "data": ["bit 7 = 1", "bit 6 = 1: sda_i is 0", "arbitration lost: lines released", "STOP by the other device", "START", "bit 7 …"]},
  {},
  {"name": "TIP", "wave": "01.......0....1......."},
  {"name": "IF", "wave": "0........1....0......."},
  {"name": "AL", "wave": "0........1....0......."},
  {"name": "BUSY", "wave": "1...........0....1...."}
],
  "head": { "text": "IF is set when a command completes and also when arbitration is lost." }
}
```

**Diagram 13 — arbitration lost, second case: a STOP condition (data line rising while the clock line is high) appears on the bus during a command and the core is not generating a STOP itself. Same reaction as in Diagram 12: both lines released within 4 clk cycles and not driven again until a new command is written, TIP = 0, AL = 1, IF = 1**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x...........", "data": ["CR ← 0x21 (RD, IACK)"]},
  {"name": "scl_o", "wave": "0..1.0..1....."},
  {"name": "sda_o", "wave": "1............."},
  {"name": "other device SDA", "wave": "1....0...1...."},
  {"name": "scl_i (clock line)", "wave": "0..1.0..1....."},
  {"name": "sda_i (data line)", "wave": "1....0...1...."},
  {"name": "", "wave": "x.4....4.99..x", "data": ["bit 7 = 1", "bit 6 = 0", "STOP on the bus", "arbitration lost: lines released"]},
  {},
  {"name": "TIP", "wave": "01........0..."},
  {"name": "IF", "wave": "0.........1..."},
  {"name": "AL", "wave": "0.........1..."},
  {"name": "BUSY", "wave": "1........0...."}
]}
```

**Diagram 14 — interrupt (each column is one `clk` cycle; register writes are drawn in the cycle of their `ack_o`): `inta_o` is 1 when IF and IEN are both 1 and 0 otherwise; it may follow IF and IEN with a delay of up to 2 clk cycles. A write to CR with IACK = 1 clears IF**

```wavedrom
{ "signal": [
  {"name": "clk", "wave": "p..............."},
  {"name": "host write", "wave": "x...5x...5x.....", "data": ["CTR ← 0xC0 (EN, IEN)", "CR ← 0x01 (IACK)"]},
  {"name": "event", "wave": "x6x.............", "data": ["command completes"]},
  {},
  {"name": "IF", "wave": "0.1.......0....."},
  {"name": "IEN", "wave": "0....1.........."},
  {"name": "inta_o", "wave": "0.....1....0...."}
],
  "head": { "text": "IF set with IEN = 0: inta_o stays 0. Setting IEN while IF = 1 raises inta_o. IACK clears IF, and inta_o falls." }
}
```

**Diagram 15 — a command written while EN = 0 is ignored: both lines stay released and SR stays 0x00**

```wavedrom
{ "signal": [
  {"name": "host write", "wave": "x5x.....", "data": ["CTR = 0x00 (EN = 0): CR ← 0x90 (STA, WR)"]},
  {"name": "scl_o", "wave": "1......."},
  {"name": "sda_o", "wave": "1......."},
  {"name": "slave SDA", "wave": "1......."},
  {"name": "scl_i (clock line)", "wave": "1......."},
  {"name": "sda_i (data line)", "wave": "1......."},
  {"name": "", "wave": "x.x....."},
  {},
  {"name": "TIP", "wave": "0......."},
  {"name": "IF", "wave": "0......."},
  {"name": "BUSY", "wave": "0......."}
]}
```

**Diagram 16 — reset during a transfer (each column is one `clk` cycle): `rst` is sampled on the rising edge of `clk`; all registers and status bits take their reset values (PRER = 0xFFFF, CTR = 0x00, SR = 0x00, `inta_o` = 0, `ack_o` = 0) and both lines are released. After reset, and while no transfer has been started, both lines are released**

```wavedrom
{ "signal": [
  {"name": "clk", "wave": "p......."},
  {"name": "rst", "wave": "0.1.0..."},
  {},
  {"name": "scl_o", "wave": "0..1...."},
  {"name": "sda_o", "wave": "0..1...."},
  {"name": "PRER", "wave": "=..=....", "data": ["0x0007", "0xFFFF"]},
  {"name": "CTR", "wave": "=..=....", "data": ["0xC0", "0x00"]},
  {"name": "SR", "wave": "=..=....", "data": ["0x43", "0x00"]},
  {"name": "inta_o", "wave": "1..0...."}
]}
```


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