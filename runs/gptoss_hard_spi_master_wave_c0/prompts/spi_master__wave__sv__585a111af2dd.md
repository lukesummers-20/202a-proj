<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design the module whose behavior is shown by the following register layouts and timing diagrams (WaveDrom notation). All logic is clocked on the rising edge of `clk_i`. In diagrams with a `clk_i` row each column is one `clk_i` cycle: inputs are sampled at the rising edge that ends the column and outputs change just after that edge. In diagrams with an `sck_o` row but no `clk_i` row each column is half an `sck_o` period. In diagrams with neither, each column is one step of a sequence and any amount of time may pass between steps. Rows named after a register or a status bit show the value a bus read would return. `x` means the value does not matter. Register layouts list bit 0 first.

**Diagram 1 — SPCR, control register, address 0, read/write, reset value 0x10. SPIE enables the interrupt, SPE enables the core, CPOL and CPHA select the SPI mode, SPR is the lower half of the rate code. MSTR always reads 1 whatever is written; the reserved bit is stored and read back but has no function**

```wavedrom
{ "reg": [
  {"name": "SPR", "bits": 2},
  {"name": "CPHA", "bits": 1},
  {"name": "CPOL", "bits": 1},
  {"name": "MSTR (reads 1)", "bits": 1},
  {"name": "reserved", "bits": 1},
  {"name": "SPE", "bits": 1},
  {"name": "SPIE", "bits": 1}
], "config": { "bits": 8 } }
```

**Diagram 2 — SPSR, status register, address 1, reads 0x05 after reset. WFFULL, WFEMPTY, RFFULL, RFEMPTY are 1 when the 4-entry write FIFO is full or empty and the 4-entry read FIFO is full or empty; the two zero bits always read 0. A write to SPSR clears SPIF if written bit 7 is 1 and clears WCOL if written bit 6 is 1; a flag whose bit is written as 0 is unchanged and the other written bits are ignored**

```wavedrom
{ "reg": [
  {"name": "RFEMPTY", "bits": 1},
  {"name": "RFFULL", "bits": 1},
  {"name": "WFEMPTY", "bits": 1},
  {"name": "WFFULL", "bits": 1},
  {"name": "0", "bits": 2},
  {"name": "WCOL", "bits": 1},
  {"name": "SPIF", "bits": 1}
], "config": { "bits": 8 } }
```

**Diagram 3 — SPER, extension register, address 3, read/write, reset value 0x00. ESPR is the upper half of the rate code, ICNT sets the interrupt block size; the reserved bits are stored and read back. (Address 2 is the data register SPDR, 8 bits: a write puts the byte into the write FIFO, a read returns the oldest byte of the read FIFO and removes it)**

```wavedrom
{ "reg": [
  {"name": "ESPR", "bits": 2},
  {"name": "reserved", "bits": 4},
  {"name": "ICNT", "bits": 2}
], "config": { "bits": 8 } }
```

**Diagram 4 — bus accesses: a write of 0x2D to SPCR, then a read of SPCR, which returns 0x3D**

```wavedrom
{ "signal": [
  {"name": "clk_i", "wave": "p......."},
  {"name": "cyc_i", "wave": "01.01.0."},
  {"name": "stb_i", "wave": "01.01.0."},
  {"name": "we_i", "wave": "x1.x0.x."},
  {"name": "adr_i", "wave": "x=.x=.x.", "data": ["0 (SPCR)", "0 (SPCR) "]},
  {"name": "dat_i", "wave": "x=.x....", "data": ["0x2D"]},
  {},
  {"name": "ack_o", "wave": "0.10.10."},
  {"name": "dat_o", "wave": "x....=x.", "data": ["0x3D"]}
],
  "head": {"text": "An access is in progress while cyc_i and stb_i are both 1. ack_o rises on the first rising clk_i edge that sees the access, is 1 for exactly one cycle per access and 0 at all other times; dat_o holds the register value while ack_o is 1. The host holds its signals until the rising edge at which it sees ack_o = 1, then drives cyc_i and stb_i to 0 for at least one cycle. Every access takes effect exactly once."}
}
```

**Diagram 5 — reset: rst_i is asynchronous and active low**

```wavedrom
{ "signal": [
  {"name": "clk_i", "wave": "p.........."},
  {"name": "rst_i", "wave": "0.1........"},
  {"name": "cyc_i", "wave": "0.1.01.01.0"},
  {"name": "stb_i", "wave": "0.1.01.01.0"},
  {"name": "we_i", "wave": "x.0.x0.x0.x"},
  {"name": "adr_i", "wave": "x.=.x=.x=.x", "data": ["0 (SPCR)", "1 (SPSR)", "3 (SPER)"]},
  {},
  {"name": "ack_o", "wave": "0..10.10.10"},
  {"name": "dat_o", "wave": "x..=x.=x.=x", "data": ["0x10", "0x05", "0x00"]},
  {"name": "sck_o", "wave": "0.........."},
  {"name": "inta_o", "wave": "0.........."}
],
  "head": {"text": "While rst_i is 0, SPCR and SPER take their reset values 0x10 and 0x00, which disables the core (SPE = 0), and ack_o is 0."}
}
```

**Diagram 6 — one transfer with CPOL = 0, CPHA = 0: the core sends 0xA6 and receives 0x3C (each column is half an sck_o period)**

```wavedrom
{ "signal": [
  {"name": "sck_o", "wave": "0.1010101010101010...."},
  {"name": "mosi_o", "wave": "x1.0.1.0...1...0.x...."},
  {"name": "bit", "wave": "x=.=.=.=.=.=.=.=.x....", "data": ["bit 7", "bit 6", "bit 5", "bit 4", "bit 3", "bit 2", "bit 1", "bit 0"]},
  {"name": "miso_i", "wave": "0....1.......0...x...."},
  {},
  {"name": "read FIFO", "wave": "=..................=..", "data": ["(empty)", "0x3C"]},
  {"name": "RFEMPTY", "wave": "1..................0.."}
],
  "head": {"text": "CPHA = 0: the slave samples mosi_o on each leading edge, so bit 7 is on mosi_o before the first leading edge and each further bit is put out at a trailing edge. The slave puts its bit 7 on miso_i before the first leading edge and changes miso_i shortly after each trailing edge; the core takes each miso_i bit at a rising clk_i edge no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse. sck_o rests at the level of CPOL (0) between transfers; the leading edge of a pulse is the edge away from that level, the trailing edge the edge back to it. Both bytes are transferred most significant bit first. The received byte is in the read FIFO, with the flags updated, no later than half a period plus 4 clk_i cycles after the last sck_o edge of the byte. mosi_o between transfers does not matter."}
}
```

**Diagram 7 — one transfer with CPOL = 0, CPHA = 1: the core sends 0xA6 and receives 0x3C (each column is half an sck_o period)**

```wavedrom
{ "signal": [
  {"name": "sck_o", "wave": "0.1010101010101010...."},
  {"name": "mosi_o", "wave": "x.1.0.1.0...1...0.x..."},
  {"name": "bit", "wave": "x.=.=.=.=.=.=.=.=.x...", "data": ["bit 7", "bit 6", "bit 5", "bit 4", "bit 3", "bit 2", "bit 1", "bit 0"]},
  {"name": "miso_i", "wave": "x.0...1.......0....x.."},
  {},
  {"name": "read FIFO", "wave": "=..................=..", "data": ["(empty)", "0x3C"]},
  {"name": "RFEMPTY", "wave": "1..................0.."}
],
  "head": {"text": "CPHA = 1: the core puts each bit on mosi_o at a leading edge and the slave samples it on the trailing edge. The slave changes miso_i shortly after each leading edge and holds it until the next leading edge, or for at least half a period after the last trailing edge of the byte; the core takes each miso_i bit no earlier than the rising clk_i edge that produces the trailing edge of that pulse and no later than half a period after it. sck_o rests at the level of CPOL (0) between transfers; the leading edge of a pulse is the edge away from that level, the trailing edge the edge back to it. Both bytes are transferred most significant bit first. The received byte is in the read FIFO, with the flags updated, no later than half a period plus 4 clk_i cycles after the last sck_o edge of the byte. mosi_o between transfers does not matter."}
}
```

**Diagram 8 — one transfer with CPOL = 1, CPHA = 0: the core sends 0xA6 and receives 0x3C (each column is half an sck_o period)**

```wavedrom
{ "signal": [
  {"name": "sck_o", "wave": "1.0101010101010101...."},
  {"name": "mosi_o", "wave": "x1.0.1.0...1...0.x...."},
  {"name": "bit", "wave": "x=.=.=.=.=.=.=.=.x....", "data": ["bit 7", "bit 6", "bit 5", "bit 4", "bit 3", "bit 2", "bit 1", "bit 0"]},
  {"name": "miso_i", "wave": "0....1.......0...x...."},
  {},
  {"name": "read FIFO", "wave": "=..................=..", "data": ["(empty)", "0x3C"]},
  {"name": "RFEMPTY", "wave": "1..................0.."}
],
  "head": {"text": "CPHA = 0: the slave samples mosi_o on each leading edge, so bit 7 is on mosi_o before the first leading edge and each further bit is put out at a trailing edge. The slave puts its bit 7 on miso_i before the first leading edge and changes miso_i shortly after each trailing edge; the core takes each miso_i bit at a rising clk_i edge no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse. sck_o rests at the level of CPOL (1) between transfers; the leading edge of a pulse is the edge away from that level, the trailing edge the edge back to it. Both bytes are transferred most significant bit first. The received byte is in the read FIFO, with the flags updated, no later than half a period plus 4 clk_i cycles after the last sck_o edge of the byte. mosi_o between transfers does not matter."}
}
```

**Diagram 9 — one transfer with CPOL = 1, CPHA = 1: the core sends 0xA6 and receives 0x3C (each column is half an sck_o period)**

```wavedrom
{ "signal": [
  {"name": "sck_o", "wave": "1.0101010101010101...."},
  {"name": "mosi_o", "wave": "x.1.0.1.0...1...0.x..."},
  {"name": "bit", "wave": "x.=.=.=.=.=.=.=.=.x...", "data": ["bit 7", "bit 6", "bit 5", "bit 4", "bit 3", "bit 2", "bit 1", "bit 0"]},
  {"name": "miso_i", "wave": "x.0...1.......0....x.."},
  {},
  {"name": "read FIFO", "wave": "=..................=..", "data": ["(empty)", "0x3C"]},
  {"name": "RFEMPTY", "wave": "1..................0.."}
],
  "head": {"text": "CPHA = 1: the core puts each bit on mosi_o at a leading edge and the slave samples it on the trailing edge. The slave changes miso_i shortly after each leading edge and holds it until the next leading edge, or for at least half a period after the last trailing edge of the byte; the core takes each miso_i bit no earlier than the rising clk_i edge that produces the trailing edge of that pulse and no later than half a period after it. sck_o rests at the level of CPOL (1) between transfers; the leading edge of a pulse is the edge away from that level, the trailing edge the edge back to it. Both bytes are transferred most significant bit first. The received byte is in the read FIFO, with the flags updated, no later than half a period plus 4 clk_i cycles after the last sck_o edge of the byte. mosi_o between transfers does not matter."}
}
```

**Diagram 10 — clock-accurate example: SPE = 1, CPOL = 0, CPHA = 0, rate code 0001 (one sck_o period = 4 clk_i cycles), ICNT = 0; the host writes 0xA6 to SPDR while no transfer is running**

```wavedrom
{ "signal": [
  {"name": "clk_i", "wave": "p......................................."},
  {"name": "cyc_i", "wave": "1.0....................................."},
  {"name": "stb_i", "wave": "1.0....................................."},
  {"name": "we_i", "wave": "1.x....................................."},
  {"name": "adr_i", "wave": "=.x.....................................", "data": ["2 (SPDR)"]},
  {"name": "dat_i", "wave": "=.x.....................................", "data": ["0xA6"]},
  {},
  {"name": "ack_o", "wave": "010....................................."},
  {"name": "sck_o", "wave": "0....1.0.1.0.1.0.1.0.1.0.1.0.1.0.1.0...."},
  {"name": "mosi_o", "wave": "x..1...0...1...0.......1.......0...x...."},
  {"name": "WFEMPTY", "wave": "1.0.1..................................."},
  {"name": "RFEMPTY", "wave": "1...................................0..."},
  {"name": "SPIF", "wave": "0...................................1..."}
],
  "head": {"text": "While SPE is 1 and the write FIFO is not empty the core removes the oldest byte and transfers it with eight sck_o pulses. The byte must have left the write FIFO (WFEMPTY = 1 again) no later than 4 clk_i cycles after the acknowledge of the write. Within one byte the number of clk_i cycles between any two consecutive sck_o edges is exactly half the period (here 2). The rate code is {ESPR, SPR}; it gives the sck_o period in clk_i cycles: 0000 = 2, 0001 = 4, 0010 = 8, 0011 = 32, 0100 = 64, 0101 = 16, 0110 = 128, 0111 = 256, 1000 = 512, 1001 = 1024, 1010 = 2048, 1011 = 4096; codes 1100 to 1111 are never used."}
}
```

**Diagram 11 — clock-accurate example: SPE = 1, CPOL = 0, CPHA = 1, rate code 0000 (one sck_o period = 2 clk_i cycles); the host writes 0xC1 and then 0x35 to SPDR**

```wavedrom
{ "signal": [
  {"name": "clk_i", "wave": "p......................................."},
  {"name": "cyc_i", "wave": "1.01.0.................................."},
  {"name": "stb_i", "wave": "1.01.0.................................."},
  {"name": "we_i", "wave": "1.x1.x.................................."},
  {"name": "adr_i", "wave": "=.x=.x..................................", "data": ["2 (SPDR)", "2 (SPDR) "]},
  {"name": "dat_i", "wave": "=.x=.x..................................", "data": ["0xC1", "0x35"]},
  {},
  {"name": "ack_o", "wave": "010.10.................................."},
  {"name": "sck_o", "wave": "0..1010101010101010.1010101010101010...."},
  {"name": "mosi_o", "wave": "x..1...0.........1.x0...1...0.1.0.1.x..."},
  {"name": "byte", "wave": "x..=...............x=...............x...", "data": ["0xC1", "0x35"]}
],
  "head": {"text": "Transfers follow each other for as long as the write FIFO is not empty, in the order the bytes were written. The time between the last sck_o edge of one byte and the first sck_o edge of the next is not fixed, but it is at least half a period."}
}
```

**Diagram 12 — four bytes A, B, C, D written back to back; the slave returns W, X, Y, Z (each column is one step)**

```wavedrom
{ "signal": [
  {"name": "host", "wave": "==========", "data": ["idle", "write SPDR = A", "write SPDR = B", "write SPDR = C", "write SPDR = D", "4 transfers done", "read SPDR", "read SPDR ", "read SPDR  ", "read SPDR   "]},
  {"name": "sent on mosi_o", "wave": "x=...x....", "data": ["A, B, C, D in this order"]},
  {"name": "dat_o with ack_o", "wave": "x.....====", "data": ["W", "X", "Y", "Z"]},
  {},
  {"name": "WFEMPTY", "wave": "1x...1...."},
  {"name": "RFFULL", "wave": "0....10..."},
  {"name": "RFEMPTY", "wave": "1x...0...1"}
],
  "head": {"text": "Both FIFOs hold 4 bytes and return them in the order they went in. Each received byte is put into the read FIFO when its transfer is complete. The host never lets the read FIFO overflow and never reads SPDR while the read FIFO is empty."}
}
```

**Diagram 13 — interrupt flag with ICNT = 2 (a block is ICNT + 1 = 3 transfers); each column is one step**

```wavedrom
{ "signal": [
  {"name": "step", "wave": "==========", "data": ["enable, ICNT = 2", "transfer 1 done", "transfer 2 done", "transfer 3 done", "write SPCR: SPIE = 1", "write SPSR = 0x40", "write SPSR = 0x80", "transfer 4 done", "transfer 5 done", "transfer 6 done"]},
  {"name": "SPIF", "wave": "0..1..0..1"},
  {"name": "SPIE", "wave": "0...1....."},
  {"name": "inta_o", "wave": "0...1.0..1"}
],
  "head": {"text": "SPIF is set each time a block of ICNT + 1 transfers has completed, counting from the moment the core was enabled or from the end of the previous block; clearing SPIF does not affect the count. inta_o is 1 when SPIF and SPIE are both 1 and 0 otherwise, and may follow them with a delay of one clk_i cycle; setting SPIE while SPIF is already 1 raises inta_o. A write to SPSR with bit 7 = 0 leaves SPIF unchanged."}
}
```

**Diagram 14 — write collision at a slow rate (the transfer of A is still running during every step); each column is one step**

```wavedrom
{ "signal": [
  {"name": "step", "wave": "=========", "data": ["idle", "write SPDR = A", "write SPDR = B", "write SPDR = C", "write SPDR = D", "write SPDR = E", "write SPDR = F", "write SPSR = 0x80", "write SPSR = 0x40"]},
  {"name": "bytes in write FIFO", "wave": "0=1======", "data": ["0 (A is being sent)", "2", "3", "4", "unspecified", "unspecified ", "unspecified  "]},
  {"name": "WFEMPTY", "wave": "1.0...x.."},
  {"name": "WFFULL", "wave": "0....1x.."},
  {"name": "WCOL", "wave": "0.....1.0"}
],
  "head": {"text": "WCOL is set when SPDR is written while the write FIFO is full. After such a write the contents of the write FIFO are unspecified, and the host will disable the core before using it again. A write to SPSR with bit 6 = 0 leaves WCOL unchanged."}
}
```

**Diagram 15 — clock-accurate example: enabling and disabling with CPOL = 1 (writes of 0x48 and then 0x08 to SPCR)**

```wavedrom
{ "signal": [
  {"name": "clk_i", "wave": "p............"},
  {"name": "cyc_i", "wave": "01.0....1.0.."},
  {"name": "stb_i", "wave": "01.0....1.0.."},
  {"name": "we_i", "wave": "x1.x....1.x.."},
  {"name": "adr_i", "wave": "x=.x....=.x..", "data": ["0 (SPCR)", "0 (SPCR) "]},
  {"name": "dat_i", "wave": "x=.x....=.x..", "data": ["0x48", "0x08"]},
  {},
  {"name": "ack_o", "wave": "0.10.....10.."},
  {"name": "SPE", "wave": "0..1......0.."},
  {"name": "sck_o", "wave": "0..1......0.."}
],
  "head": {"text": "While SPE is 0, sck_o is 0 whatever CPOL is. After SPE is set, sck_o must be at the level of CPOL within 2 clk_i cycles, and the host waits at least 4 cycles before writing data. The host changes CPOL, CPHA, the rate code and ICNT only in a write that leaves SPE at 0, or while SPE is 0."}
}
```

**Diagram 16 — disabling the core during a transfer (ICNT = 0); each column is one step**

```wavedrom
{ "signal": [
  {"name": "step", "wave": "========", "data": ["2 bytes waiting, 1 received, SPIF = 1", "write SPCR: SPE = 0", "write SPDR = Q", "read SPCR, SPER", "write SPCR: SPE = 1", "(wait)", "write SPDR = R", "transfer done"]},
  {"name": "SPE", "wave": "10..1..."},
  {"name": "SPSR", "wave": "======x=", "data": ["0x80", "0x05", "0x05 ", "0x05  ", "0x05   ", "0x05    ", "0x84"]},
  {"name": "sck_o", "wave": "=0======", "data": ["pulses", "0 ", "0  ", "CPOL", "CPOL ", "pulses for R", "CPOL  "]},
  {"name": "sent on mosi_o", "wave": "x.....=x", "data": ["R only"]}
],
  "head": {"text": "While SPE is 0 the core is disabled: both FIFOs are empty, SPIF and WCOL are 0, any transfer in progress is abandoned, the count of transfers towards SPIF starts again, writes to SPDR are ignored, and sck_o is 0. SPCR and SPER can be read and written as usual. Bytes that were waiting when the core was disabled are never sent."}
}
```


# Language requirements

Write the module in synthesizable SystemVerilog: use `logic` for all internal signals, `always_ff @(posedge clk)` for sequential logic, `always_comb` for combinational logic, and `typedef enum logic [...]` for any state machine states. Use `typedef struct packed` where a grouped record is natural. Do not use `reg`, `wire` (except where a net is required), `always @*`, or integer-coded states.

# Module header (use verbatim)

```systemverilog
module spi_master (
    input  logic       clk_i,   // system clock
    input  logic       rst_i,   // active-LOW asynchronous reset
    input  logic       cyc_i,   // bus cycle valid
    input  logic       stb_i,   // bus strobe
    input  logic [1:0] adr_i,   // register address
    input  logic       we_i,    // 1 = write, 0 = read
    input  logic [7:0] dat_i,   // write data
    output logic [7:0] dat_o,   // read data
    output logic       ack_o,   // bus acknowledge
    output logic       inta_o,  // interrupt request
    output logic       sck_o,   // SPI clock
    output logic       mosi_o,  // SPI data out (master out, slave in)
    input  logic       miso_i   // SPI data in (master in, slave out)
);
```

Write the complete module now.