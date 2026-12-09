<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design an SPI master that a host controls through four 8-bit registers on a simple synchronous bus. The clock is `clk_i` and all logic is clocked on its rising edge. The reset `rst_i` is asynchronous and active low. The SPI side has a clock output `sck_o`, a data output `mosi_o` and a data input `miso_i`; there is no slave-select pin. The module contains a 4-entry write FIFO for bytes waiting to be sent and a 4-entry read FIFO for bytes that have been received.

A bus access is in progress while `cyc_i` and `stb_i` are both 1; during an access `adr_i` selects the register, `we_i` is 1 for a write and 0 for a read, and `dat_i` carries the write data. The host holds all of these signals stable until the rising edge of `clk_i` at which it sees `ack_o` at 1, and then drives `cyc_i` and `stb_i` to 0 for at least one cycle before the next access. The module raises `ack_o` on the first rising edge of `clk_i` at which it sees the access, so that the host sees it on the following edge, and `ack_o` is 1 for exactly one cycle per access and 0 at all other times. For a read, `dat_o` must hold the register value while `ack_o` is 1. Every access takes effect exactly once.

Address 0 is the control register SPCR, readable and writable, with reset value 0x10. Bit 7 is SPIE, the interrupt enable. Bit 6 is SPE, the enable bit of the whole core. Bit 5 is reserved; it is stored and read back but has no function. Bit 4 is MSTR and always reads 1 whatever is written. Bit 3 is CPOL, bit 2 is CPHA, and bits 1 to 0 are SPR. Address 3 is the extension register SPER, readable and writable, with reset value 0x00. Bits 7 to 6 are ICNT, bits 1 to 0 are ESPR, and bits 5 to 2 are reserved, stored and read back. Address 1 is the status register SPSR. Bit 7 is SPIF, bit 6 is WCOL, bits 5 and 4 read as 0, bit 3 is WFFULL, bit 2 is WFEMPTY, bit 1 is RFFULL and bit 0 is RFEMPTY; the last four are 1 when the write FIFO is full, the write FIFO is empty, the read FIFO is full and the read FIFO is empty, so SPSR reads 0x05 after reset. A write to SPSR clears SPIF if bit 7 of the written data is 1 and clears WCOL if bit 6 is 1; the other written bits are ignored and a flag whose bit is written as 0 is left unchanged. Address 2 is the data register SPDR: a write puts the byte into the write FIFO, and a read returns the oldest byte of the read FIFO and removes it.

While SPE is 1 and the write FIFO is not empty, the core removes the oldest byte from the write FIFO and transfers it, most significant bit first, generating eight pulses on `sck_o`; in the same eight pulses it receives one byte from `miso_i`, most significant bit first, and when the transfer is complete it puts the received byte into the read FIFO. Transfers follow each other for as long as the write FIFO is not empty. If the core is enabled and no transfer is running, a byte written to SPDR must have left the write FIFO, so that WFEMPTY is 1 again, no later than 4 clock cycles after the acknowledge of the write. Between transfers `sck_o` rests at the level of CPOL. In each pulse the leading edge is the edge away from that level and the trailing edge is the edge back to it. The 4-bit rate code formed by ESPR as the upper two bits and SPR as the lower two bits selects the length of one `sck_o` period in `clk_i` cycles: code 0000 gives 2, 0001 gives 4, 0010 gives 8, 0011 gives 32, 0100 gives 64, 0101 gives 16, 0110 gives 128, 0111 gives 256, 1000 gives 512, 1001 gives 1024, 1010 gives 2048 and 1011 gives 4096; codes 1100 to 1111 are never used. The clock has a 50% duty cycle: within one byte, the number of `clk_i` cycles between any two consecutive edges of `sck_o` must be exactly half the period. The time between the last edge of one byte and the first edge of the next is not fixed, but it must be at least half a period.

If CPHA is 0, the slave samples `mosi_o` on each leading edge, so the first bit must be on `mosi_o` before the first leading edge and each further bit is put out at a trailing edge. The slave puts its first bit on `miso_i` before the first leading edge and changes `miso_i` shortly after each trailing edge, so the core must take each bit from `miso_i` at a rising edge of `clk_i` no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse. If CPHA is 1, the core puts each bit on `mosi_o` at a leading edge and the slave samples it on the trailing edge. The slave changes `miso_i` shortly after each leading edge and holds it until the next leading edge, or for at least half a period after the last trailing edge of the byte, so the core must take each bit no earlier than the rising edge of `clk_i` that produces the trailing edge of that pulse and no later than half a period after it. In both cases the received byte must be in the read FIFO, with the flags updated, no later than half a period plus 4 `clk_i` cycles after the last `sck_o` edge of the byte. The value of `mosi_o` between transfers does not matter.

SPIF is set each time a block of ICNT + 1 transfers has completed, counting from the moment the core was enabled or from the end of the previous block; clearing SPIF does not affect the count. The output `inta_o` is 1 when SPIF and SPIE are both 1 and 0 otherwise, and it may follow them with a delay of one clock cycle; setting SPIE while SPIF is already 1 raises `inta_o`. WCOL is set when SPDR is written while the write FIFO is full. After such a write the contents of the write FIFO are unspecified, and the host will disable the core before using it again. The host never lets the read FIFO overflow and never reads SPDR while the read FIFO is empty.

While SPE is 0 the core is disabled: both FIFOs are empty, SPIF and WCOL are 0, any transfer in progress is abandoned, the count of transfers towards SPIF starts again, writes to SPDR are ignored, and `sck_o` is 0. SPCR and SPER can be read and written as usual. After SPE is set, `sck_o` must be at the level of CPOL within 2 clock cycles, and the host waits at least 4 cycles before writing data. The host changes CPOL, CPHA, the rate code and ICNT only in a write that leaves SPE at 0, or while SPE is 0. When `rst_i` is 0 the registers SPCR and SPER take their reset values, which disables the core, and `ack_o` is 0.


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