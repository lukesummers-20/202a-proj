<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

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