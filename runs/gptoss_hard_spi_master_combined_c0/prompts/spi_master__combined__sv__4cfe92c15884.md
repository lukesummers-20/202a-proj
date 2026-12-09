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

Design an SPI master that a host controls through four 8-bit registers on a simple synchronous bus. The clock is `clk_i` and all logic is clocked on its rising edge. The reset `rst_i` is asynchronous and active low. The SPI side has a clock output `sck_o`, a data output `mosi_o` and a data input `miso_i`; there is no slave-select pin. The module contains a 4-entry write FIFO for bytes waiting to be sent and a 4-entry read FIFO for bytes that have been received.

A bus access is in progress while `cyc_i` and `stb_i` are both 1; during an access `adr_i` selects the register, `we_i` is 1 for a write and 0 for a read, and `dat_i` carries the write data. The host holds all of these signals stable until the rising edge of `clk_i` at which it sees `ack_o` at 1, and then drives `cyc_i` and `stb_i` to 0 for at least one cycle before the next access. The module raises `ack_o` on the first rising edge of `clk_i` at which it sees the access, so that the host sees it on the following edge, and `ack_o` is 1 for exactly one cycle per access and 0 at all other times. For a read, `dat_o` must hold the register value while `ack_o` is 1. Every access takes effect exactly once.

Address 0 is the control register SPCR, readable and writable, with reset value 0x10. Bit 7 is SPIE, the interrupt enable. Bit 6 is SPE, the enable bit of the whole core. Bit 5 is reserved; it is stored and read back but has no function. Bit 4 is MSTR and always reads 1 whatever is written. Bit 3 is CPOL, bit 2 is CPHA, and bits 1 to 0 are SPR. Address 3 is the extension register SPER, readable and writable, with reset value 0x00. Bits 7 to 6 are ICNT, bits 1 to 0 are ESPR, and bits 5 to 2 are reserved, stored and read back. Address 1 is the status register SPSR. Bit 7 is SPIF, bit 6 is WCOL, bits 5 and 4 read as 0, bit 3 is WFFULL, bit 2 is WFEMPTY, bit 1 is RFFULL and bit 0 is RFEMPTY; the last four are 1 when the write FIFO is full, the write FIFO is empty, the read FIFO is full and the read FIFO is empty, so SPSR reads 0x05 after reset. A write to SPSR clears SPIF if bit 7 of the written data is 1 and clears WCOL if bit 6 is 1; the other written bits are ignored and a flag whose bit is written as 0 is left unchanged. Address 2 is the data register SPDR: a write puts the byte into the write FIFO, and a read returns the oldest byte of the read FIFO and removes it.

While SPE is 1 and the write FIFO is not empty, the core removes the oldest byte from the write FIFO and transfers it, most significant bit first, generating eight pulses on `sck_o`; in the same eight pulses it receives one byte from `miso_i`, most significant bit first, and when the transfer is complete it puts the received byte into the read FIFO. Transfers follow each other for as long as the write FIFO is not empty. If the core is enabled and no transfer is running, a byte written to SPDR must have left the write FIFO, so that WFEMPTY is 1 again, no later than 4 clock cycles after the acknowledge of the write. Between transfers `sck_o` rests at the level of CPOL. In each pulse the leading edge is the edge away from that level and the trailing edge is the edge back to it. The 4-bit rate code formed by ESPR as the upper two bits and SPR as the lower two bits selects the length of one `sck_o` period in `clk_i` cycles: code 0000 gives 2, 0001 gives 4, 0010 gives 8, 0011 gives 32, 0100 gives 64, 0101 gives 16, 0110 gives 128, 0111 gives 256, 1000 gives 512, 1001 gives 1024, 1010 gives 2048 and 1011 gives 4096; codes 1100 to 1111 are never used. The clock has a 50% duty cycle: within one byte, the number of `clk_i` cycles between any two consecutive edges of `sck_o` must be exactly half the period. The time between the last edge of one byte and the first edge of the next is not fixed, but it must be at least half a period.

If CPHA is 0, the slave samples `mosi_o` on each leading edge, so the first bit must be on `mosi_o` before the first leading edge and each further bit is put out at a trailing edge. The slave puts its first bit on `miso_i` before the first leading edge and changes `miso_i` shortly after each trailing edge, so the core must take each bit from `miso_i` at a rising edge of `clk_i` no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse. If CPHA is 1, the core puts each bit on `mosi_o` at a leading edge and the slave samples it on the trailing edge. The slave changes `miso_i` shortly after each leading edge and holds it until the next leading edge, or for at least half a period after the last trailing edge of the byte, so the core must take each bit no earlier than the rising edge of `clk_i` that produces the trailing edge of that pulse and no later than half a period after it. In both cases the received byte must be in the read FIFO, with the flags updated, no later than half a period plus 4 `clk_i` cycles after the last `sck_o` edge of the byte. The value of `mosi_o` between transfers does not matter.

SPIF is set each time a block of ICNT + 1 transfers has completed, counting from the moment the core was enabled or from the end of the previous block; clearing SPIF does not affect the count. The output `inta_o` is 1 when SPIF and SPIE are both 1 and 0 otherwise, and it may follow them with a delay of one clock cycle; setting SPIE while SPIF is already 1 raises `inta_o`. WCOL is set when SPDR is written while the write FIFO is full. After such a write the contents of the write FIFO are unspecified, and the host will disable the core before using it again. The host never lets the read FIFO overflow and never reads SPDR while the read FIFO is empty.

While SPE is 0 the core is disabled: both FIFOs are empty, SPIF and WCOL are 0, any transfer in progress is abandoned, the count of transfers towards SPIF starts again, writes to SPDR are ignored, and `sck_o` is 0. SPCR and SPER can be read and written as usual. After SPE is set, `sck_o` must be at the level of CPOL within 2 clock cycles, and the host waits at least 4 cycles before writing data. The host changes CPOL, CPHA, the rate code and ICNT only in a write that leaves SPE at 0, or while SPE is 0. When `rst_i` is 0 the registers SPCR and SPER take their reset values, which disables the core, and `ack_o` is 0.


## Table description

Design the module described by the following tables.

**Interface**

| Signal | Dir | Width | Description |
|---|---|---|---|
| clk_i | in | 1 | clock; all logic is clocked on its rising edge |
| rst_i | in | 1 | asynchronous reset, active low |
| cyc_i | in | 1 | bus cycle valid |
| stb_i | in | 1 | bus strobe; a bus access is in progress while cyc_i = 1 and stb_i = 1 |
| adr_i | in | 2 | register address |
| we_i | in | 1 | 1 = write access, 0 = read access |
| dat_i | in | 8 | write data |
| dat_o | out | 8 | read data |
| ack_o | out | 1 | bus acknowledge |
| inta_o | out | 1 | interrupt request |
| sck_o | out | 1 | SPI clock |
| mosi_o | out | 1 | SPI data output |
| miso_i | in | 1 | SPI data input |

**Structure**

| Item | Value |
|---|---|
| Role | SPI master; there is no slave-select pin |
| Write FIFO | 4 entries; bytes waiting to be sent, sent in the order written |
| Read FIFO | 4 entries; bytes received, read in the order received |

**Bus access rules**

| Rule | Requirement |
|---|---|
| B1 | ack_o rises on the first rising edge of clk_i at which the module sees an access, so the host sees it on the following edge |
| B2 | ack_o is 1 for exactly one cycle per access and 0 at all other times |
| B3 | for a read, dat_o holds the register value while ack_o = 1 |
| B4 | every access takes effect exactly once |

**Register map**

| adr_i | Name | Reset value | Write | Read |
|---|---|---|---|---|
| 0 | SPCR | 0x10 | control register (see SPCR bits) | returns SPCR |
| 1 | SPSR | reads 0x05 | clears SPIF if written bit 7 = 1; clears WCOL if written bit 6 = 1; other written bits ignored; a flag whose bit is written as 0 is unchanged | returns SPSR (see SPSR bits) |
| 2 | SPDR | — | puts the byte into the write FIFO | returns the oldest byte of the read FIFO and removes it |
| 3 | SPER | 0x00 | extension register (see SPER bits) | returns SPER |

**SPCR bits**

| Bit | Name | Access | Function |
|---|---|---|---|
| 7 | SPIE | read/write | interrupt enable |
| 6 | SPE | read/write | enable bit of the whole core |
| 5 | reserved | read/write | stored and read back; no function |
| 4 | MSTR | read | always reads 1 whatever is written |
| 3 | CPOL | read/write | level at which sck_o rests between transfers |
| 2 | CPHA | read/write | clock phase (see SPI modes) |
| 1:0 | SPR | read/write | lower two bits of the rate code |

**SPER bits**

| Bit | Name | Access | Function |
|---|---|---|---|
| 7:6 | ICNT | read/write | SPIF block size is ICNT + 1 transfers |
| 5:2 | reserved | read/write | stored and read back; no function |
| 1:0 | ESPR | read/write | upper two bits of the rate code |

**SPSR bits**

| Bit | Name | Value |
|---|---|---|
| 7 | SPIF | interrupt flag (see Flags and interrupt) |
| 6 | WCOL | write collision flag (see Flags and interrupt) |
| 5:4 | — | read as 0 |
| 3 | WFFULL | 1 when the write FIFO is full |
| 2 | WFEMPTY | 1 when the write FIFO is empty |
| 1 | RFFULL | 1 when the read FIFO is full |
| 0 | RFEMPTY | 1 when the read FIFO is empty |

**Rate code {ESPR, SPR} → length of one sck_o period in clk_i cycles**

| Code | Period | Code | Period | Code | Period |
|---|---|---|---|---|---|
| 0000 | 2 | 0100 | 64 | 1000 | 512 |
| 0001 | 4 | 0101 | 16 | 1001 | 1024 |
| 0010 | 8 | 0110 | 128 | 1010 | 2048 |
| 0011 | 32 | 0111 | 256 | 1011 | 4096 |

**Transfer rules**

| Rule | Condition | Action |
|---|---|---|
| T1 | SPE = 1 and the write FIFO is not empty | remove the oldest byte from the write FIFO and transfer it: eight pulses on sck_o, byte sent on mosi_o most significant bit first, one byte received from miso_i in the same eight pulses, most significant bit first |
| T2 | a transfer is complete | put the received byte into the read FIFO |
| T3 | a transfer is complete and the write FIFO is not empty | the next transfer follows; transfers follow each other for as long as the write FIFO is not empty |
| T4 | between transfers | sck_o rests at the level of CPOL; the value of mosi_o does not matter |
| T5 | each pulse | leading edge = the edge of sck_o away from the level of CPOL; trailing edge = the edge back to it |

**SPI modes**

| CPHA | mosi_o | miso_i as driven by the slave | When the core takes each miso_i bit |
|---|---|---|---|
| 0 | the slave samples mosi_o on each leading edge: the first bit is on mosi_o before the first leading edge and each further bit is put out at a trailing edge | first bit on miso_i before the first leading edge; miso_i changes shortly after each trailing edge | at a rising edge of clk_i no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse |
| 1 | each bit is put on mosi_o at a leading edge; the slave samples it on the trailing edge | miso_i changes shortly after each leading edge and is held until the next leading edge, or for at least half a period after the last trailing edge of the byte | no earlier than the rising edge of clk_i that produces the trailing edge of that pulse and no later than half a period after it |

**Flags and interrupt**

| Item | Rule |
|---|---|
| SPIF set | each time a block of ICNT + 1 transfers has completed, counting from the moment the core was enabled or from the end of the previous block |
| SPIF clear | write to SPSR with bit 7 = 1; clearing SPIF does not affect the count of transfers |
| WCOL set | SPDR is written while the write FIFO is full |
| WCOL clear | write to SPSR with bit 6 = 1 |
| inta_o | 1 when SPIF = 1 and SPIE = 1, otherwise 0; may follow them with a delay of one clock cycle; setting SPIE while SPIF is already 1 raises inta_o |

**Disabled state and reset**

| Condition | Effect |
|---|---|
| SPE = 0 | both FIFOs are empty; SPIF = 0 and WCOL = 0; any transfer in progress is abandoned; the count of transfers towards SPIF starts again; writes to SPDR are ignored; sck_o = 0; SPCR and SPER can be read and written as usual |
| SPE is set | sck_o is at the level of CPOL within 2 clock cycles |
| rst_i = 0 | SPCR and SPER take their reset values (which disables the core); ack_o = 0 |

**Timing requirements**

| Parameter | Value |
|---|---|
| sck_o duty cycle | 50%: within one byte, the number of clk_i cycles between any two consecutive edges of sck_o is exactly half the period |
| Time between the last sck_o edge of one byte and the first sck_o edge of the next | not fixed, but at least half a period |
| Core enabled, no transfer running, byte written to SPDR → byte has left the write FIFO (WFEMPTY = 1 again) | no later than 4 clock cycles after the acknowledge of the write |
| Last sck_o edge of a byte → received byte in the read FIFO with the flags updated | no later than half a period plus 4 clk_i cycles |

**Environment guarantees**

| Guarantee |
|---|
| The host holds cyc_i, stb_i, adr_i, we_i and dat_i stable until the rising edge of clk_i at which it sees ack_o = 1, then drives cyc_i and stb_i to 0 for at least one cycle before the next access |
| Rate codes 1100 to 1111 are never used |
| The host changes CPOL, CPHA, the rate code and ICNT only in a write that leaves SPE at 0, or while SPE = 0 |
| After setting SPE the host waits at least 4 cycles before writing data |
| The host never lets the read FIFO overflow and never reads SPDR while the read FIFO is empty |
| After a write collision the host disables the core before using it again |

**Unspecified behaviour**

| Item |
|---|
| The contents of the write FIFO after SPDR was written while the write FIFO was full |
| The value of mosi_o between transfers |


## Wave description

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