<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design the module whose behavior is shown by the following timing diagrams (WaveDrom notation). `clk` is the system clock and is much faster than the I2C bus; `rst` is an active-high synchronous reset. `scl` is the I2C clock line, driven only by the master. The I2C data line is open-drain: `sda_i` is the level of the line as seen on the bus (low if the master or this device pulls it low), and `sda_o` is this device's contribution (0 = pull the line low, 1 = release it). `scl` and `sda_i` are not synchronous to `clk`. In Diagrams 1–5 each column is half an `scl` period and `clk` is not drawn; in Diagrams 6–11 each column is one whole byte with its acknowledge bit, or one START (S), repeated START (Sr) or STOP (P) condition.

**Diagram 1 — START, address byte 0x78 (device address 0x3C, direction bit 0 = write), acknowledged by this device**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "1.0101010101010101010101"},
  {"name": "sda_i", "wave": "10..1.......0..........."},
  {"name": "sda_o", "wave": "1.................0.1..."},
  {"name": "bit", "wave": "x34.4.4.4.4.4.4.4.5.7.7.", "data": ["S", "a6", "a5", "a4", "a3", "a2", "a1", "a0", "W", "ACK", "7", "6"]}
],
  "head": { "text": "START = sda_i falls while scl is high; apart from START and STOP the data line changes only while scl is low. Bytes are sent MSB first, one bit per scl pulse, valid while scl is high. The first byte after a START holds a 7-bit device address (bits 7..1) and the direction (bit 0). This device's address is 0x3C: it pulls sda_o low for the 9th pulse (ACK) and releases it in the low phase after that pulse." }
}
```

**Diagram 2 — write transfer: a data byte (0x89, written to register 0) is acknowledged; the register output changes; STOP**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "01010101010101010101."},
  {"name": "sda_i", "wave": "1.0.....1.0...1.0...1"},
  {"name": "sda_o", "wave": "1...............0.1.."},
  {"name": "bit", "wave": "7.7.7.7.7.7.7.7.5.3..", "data": ["7", "6", "5", "4", "3", "2", "1", "0", "ACK", "P"]},
  {},
  {"name": "reg0_o", "wave": "=...............=....", "data": ["old", "0x89"]}
],
  "head": { "text": "STOP = sda_i rises while scl is high. reg0_o must have the new value no later than the falling edge of scl that ends the acknowledge bit. Every byte of a write transfer is acknowledged like this." }
}
```

**Diagram 3 — read transfer: address byte 0x79 (direction bit 1 = read), then this device sends 0xAB; the master acknowledges, so the next byte (0xCD) follows**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "1.0101010101010101010101010101010101010101"},
  {"name": "sda_i", "wave": "10..1.......0...1.0.1.0.1.0.1.0.1...0.1..."},
  {"name": "sda_o", "wave": "1.................0.1.0.1.0.1.0.1........."},
  {"name": "bit", "wave": "x34.4.4.4.4.4.4.4.5.6.6.6.6.6.6.6.6.5.6.6.", "data": ["S", "a6", "a5", "a4", "a3", "a2", "a1", "a0", "R", "ACK", "7", "6", "5", "4", "3", "2", "1", "0", "master ACK", "7", "6"]}
],
  "head": { "text": "This device drives each data bit on sda_o (0 = pull low, 1 = release) and releases sda_o for the 9th pulse, in which the master acknowledges by pulling the line low." }
}
```

**Diagram 4 — read transfer: the master does not acknowledge the byte (sda_i high during the 9th pulse); this device releases the line and sends nothing more until the next START**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "0101010101."},
  {"name": "sda_i", "wave": "1.0.1...0.1"},
  {"name": "sda_o", "wave": "1.0.1......"},
  {"name": "bit", "wave": "6.6.6.5.3..", "data": ["2", "1", "0", "no ACK", "P"]}
]
}
```

**Diagram 5 — a START at any time, also in the middle of a byte or transfer, begins a new transfer: the partial byte is discarded and the next 8 bits are a new address byte**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "1.01010101.010101"},
  {"name": "sda_i", "wave": "10..1.....0..1..."},
  {"name": "sda_o", "wave": "1................"},
  {"name": "bit", "wave": "x34.4.4.3..4.4.4.", "data": ["S", "a6", "a5", "a4", "Sr", "a6", "a5", "a4"]}
]
}
```

**Diagram 6 — write transfer: the first byte after the address byte is stored in the 8-bit register pointer; each further byte is written to the register selected by the pointer, then the pointer is increased by 1**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "34444443", "data": ["S", "0x78", "0x00", "0x89", "0xAB", "0xCD", "0xEF", "P"]},
  {"name": "9th bit", "wave": "x555555x", "data": ["ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device"]},
  {},
  {"name": "pointer", "wave": "x.=====.", "data": ["0x00", "0x01", "0x02", "0x03", "0x04"]},
  {"name": "reg0_o", "wave": "x..=....", "data": ["0x89"]},
  {"name": "reg1_o", "wave": "x...=...", "data": ["0xAB"]},
  {"name": "reg2_o", "wave": "x....=..", "data": ["0xCD"]},
  {"name": "reg3_o", "wave": "x.....=.", "data": ["0xEF"]}
],
  "head": { "text": "Each row shows the value after the byte in that column. Registers 0 to 3 are read/write and drive reg0_o to reg3_o. The pointer and registers 0 to 3 are unspecified (x) after reset until they are written over the bus." }
}
```

**Diagram 7 — set the pointer, STOP, then a read transfer: each byte sent is the register selected by the pointer, and the pointer is increased by 1 after every byte, including the last one**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "34433466663", "data": ["S", "0x78", "0x00", "P", "S", "0x79", "0x89", "0xAB", "0xCD", "0xEF", "P"]},
  {"name": "9th bit", "wave": "x55x.55555x", "data": ["ACK by device", "ACK by device", "ACK by device", "ACK by master", "ACK by master", "ACK by master", "no ACK"]},
  {},
  {"name": "pointer", "wave": "=.=...====.", "data": ["0x04", "0x00", "0x01", "0x02", "0x03", "0x04"]}
],
  "head": { "text": "Continues from Diagram 6. The bytes 0x89, 0xAB, 0xCD, 0xEF are sent by this device. The pointer is changed only by the pointer byte of a write transfer and by the increment after each byte written or read; STOP, START and the address byte leave it unchanged." }
}
```

**Diagram 8 — registers 4 to 7 are read-only and return the current values of reg4_i to reg7_i; a write to them is acknowledged and advances the pointer but has no other effect**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "34444334433466663", "data": ["S", "0x78", "0x04", "0xFF", "0xFF", "P", "S", "0x78", "0x04", "P", "S", "0x79", "0x12", "0x34", "0x56", "0x78", "P"]},
  {"name": "9th bit", "wave": "x5555x.55x.55555x", "data": ["ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by master", "ACK by master", "ACK by master", "no ACK"]},
  {},
  {"name": "pointer", "wave": "=..==...=...====.", "data": ["0x04", "0x05", "0x06", "0x04", "0x05", "0x06", "0x07", "0x08"]},
  {"name": "reg4_i", "wave": "=................", "data": ["0x12"]},
  {"name": "reg5_i", "wave": "=................", "data": ["0x34"]},
  {"name": "reg6_i", "wave": "=................", "data": ["0x56"]},
  {"name": "reg7_i", "wave": "=................", "data": ["0x78"]}
],
  "head": { "text": "reg0_o to reg3_o are unchanged by this sequence." }
}
```

**Diagram 9 — repeated START (no STOP between the two parts), and the pointer keeps its value across STOP conditions, repeated STARTs and transfers in either direction**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "34434663346334663", "data": ["S", "0x78", "0x01", "Sr", "0x79", "0xAB", "0xCD", "P", "S", "0x79", "0xEF", "P", "S", "0x79", "0x12", "0x34", "P"]},
  {"name": "9th bit", "wave": "x55x555x.55x.555x", "data": ["ACK by device", "ACK by device", "ACK by device", "ACK by master", "no ACK", "ACK by device", "no ACK", "ACK by device", "ACK by master", "no ACK"]},
  {},
  {"name": "pointer", "wave": "=.=..==...=...==.", "data": ["0x08", "0x01", "0x02", "0x03", "0x04", "0x05", "0x06"]}
],
  "head": { "text": "Register contents as left by Diagrams 6 to 8: registers 1, 2, 3 hold 0xAB, 0xCD, 0xEF and reg4_i, reg5_i are 0x12, 0x34. A read transfer continues from wherever the previous transfer left the pointer." }
}
```

**Diagram 10 — an address byte with any other device address (here 0x3D: 0x7A write, 0x7B read) is not acknowledged; this device keeps sda_o at 1 and ignores everything until the next START**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "344433443", "data": ["S", "0x7A", "0x00", "0x55", "P", "S", "0x7B", "0xFF", "P"]},
  {"name": "9th bit", "wave": "x555x.55x", "data": ["no ACK", "no ACK", "no ACK", "no ACK", "no ACK"]},
  {},
  {"name": "sda_o", "wave": "=........", "data": ["1"]},
  {"name": "pointer", "wave": "=........", "data": ["0x06"]}
],
  "head": { "text": "No register and not the pointer is changed. In the second transfer nobody drives the line, so the master reads 0xFF." }
}
```

**Diagram 11 — registers 8 to 255 read as 0x00 and writes to them are acknowledged and ignored; the pointer wraps from 255 to 0**

```wavedrom
{ "signal": [
  {"name": "bus", "wave": "34444443344334666663", "data": ["S", "0x78", "0xFE", "0x01", "0x02", "0x03", "0x04", "P", "S", "0x78", "0xFE", "P", "S", "0x79", "0x00", "0x00", "0x03", "0x04", "0xCD", "P"]},
  {"name": "9th bit", "wave": "x555555x.55x.555555x", "data": ["ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by device", "ACK by master", "ACK by master", "ACK by master", "ACK by master", "no ACK"]},
  {},
  {"name": "pointer", "wave": "=.=====...=...=====.", "data": ["0x06", "0xFE", "0xFF", "0x00", "0x01", "0x02", "0xFE", "0xFF", "0x00", "0x01", "0x02", "0x03"]},
  {"name": "reg0_o", "wave": "=....=..............", "data": ["0x89", "0x03"]},
  {"name": "reg1_o", "wave": "=.....=.............", "data": ["0xAB", "0x04"]}
],
  "head": { "text": "0x01 and 0x02 go to registers 254 and 255 and are ignored; 0x03 and 0x04 are written to registers 0 and 1. Register 2 still holds 0xCD." }
}
```

**Diagram 12 — timing; here each column is 30 clk cycles, drawn at the master's fastest allowed timing**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "1.0.1.0.1.0."},
  {"name": "sda_i", "wave": "1..0......10"},
  {"name": "sda_o", "wave": "1.....0...1."},
  {"name": "bit", "wave": "4.4...5...7.", "data": ["bit 1 = 1", "bit 0 = 0", "ACK by device", "next bit 7 = 0"]}
],
  "head": { "text": "The master guarantees: scl low for at least 60 clk cycles and high for at least 60; it changes the data line no earlier than 30 cycles after a falling edge of scl and no later than 30 cycles before the next rising edge; the data line is stable for at least 60 cycles before and after the edge that forms a START or STOP. This device changes sda_o only while scl is low, must have sda_o at its new value within 30 clk cycles of each falling edge of scl (also when it releases the line after an acknowledge bit or after the last bit of a byte it has sent), and holds it for as long as scl is high." }
}
```

**Diagram 13 — glitch filter; here each column is one clk cycle. A pulse on scl or sda_i that lasts 4 clk cycles or fewer must be ignored: it is not a clock edge, not a START and not a STOP**

```wavedrom
{ "signal": [
  {"name": "scl", "wave": "0....1...0....1............."},
  {"name": "sda_i", "wave": "1..................0...1...."},
  {"name": "effect", "wave": "x....9...x.........9...x....", "data": ["ignored: no bit clocked", "ignored: no START"]}
],
  "head": { "text": "scl and sda_i are not synchronous to clk and may carry such glitches. Only the surroundings of each pulse are drawn: real levels from the master last at least 30 clk cycles (Diagram 12)." }
}
```

**Diagram 14 — reset during a transfer; each column is one clk cycle. rst is sampled on the rising edge of clk; the transfer in progress is abandoned and the data line is released**

```wavedrom
{ "signal": [
  {"name": "clk", "wave": "p......."},
  {"name": "rst", "wave": "0.1.0..."},
  {"name": "sda_o", "wave": "0..1...."}
],
  "head": { "text": "After reset the master keeps both lines released for at least 60 clk cycles before it starts a transfer with a START. The contents of registers 0 to 3 and of the pointer after reset are unspecified until they are written over the bus." }
}
```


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