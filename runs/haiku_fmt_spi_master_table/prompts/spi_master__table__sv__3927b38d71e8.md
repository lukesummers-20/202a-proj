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