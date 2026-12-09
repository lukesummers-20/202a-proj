<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design an I2C bus master that a host controls through registers on a simple synchronous bus. All logic is clocked on the rising edge of `clk`, and `rst` is an active-high synchronous reset. The two I2C lines are open-drain and each is split into two pins: `scl_i` and `sda_i` are the levels of the clock and data lines as seen on the bus, and `scl_o` and `sda_o` are this device's contribution, where 0 means the device pulls the line low and 1 means it releases the line. Other devices can pull either line low at any time, so the level on `scl_i` or `sda_i` can be 0 while the corresponding output is 1.

A register access is in progress while `cyc_i` and `stb_i` are both 1; `adr_i` selects the register, `we_i` is 1 for a write and 0 for a read, and `dat_i` carries the write data. The host holds these signals stable until the rising edge of `clk` at which it sees `ack_o` at 1, and then drives `cyc_i` and `stb_i` to 0 for at least one cycle. The module raises `ack_o` on the first rising edge at which it sees the access, `ack_o` is 1 for exactly one cycle per access and 0 otherwise, `dat_o` holds the read value while `ack_o` is 1, and every access takes effect exactly once.

Addresses 0 and 1 are the low and high bytes of the 16-bit prescale register PRER, readable and writable, with reset value 0xFFFF. Address 2 is the control register CTR, readable and writable, with reset value 0x00: bit 7 is EN, which enables the core, and bit 6 is IEN, which enables the interrupt output; the host writes the other bits as 0. A write to address 3 loads the transmit register TXR and a read of address 3 returns the receive register RXR. A write to address 4 goes to the command register CR and a read of address 4 returns the status register SR. Addresses 5 to 7 are not used. In CR, bit 7 is STA, bit 6 is STO, bit 5 is RD, bit 4 is WR, bit 3 is ACK and bit 0 is IACK; the other bits are written as 0. In SR, bit 7 is RxACK, bit 6 is BUSY, bit 5 is AL, bit 1 is TIP, bit 0 is IF, and bits 4 to 2 read as 0. SR reads 0x00 after reset.

A write to CR with RD, WR or STO set starts a command; while EN is 0 such a write is ignored. A command is carried out in this order. If STA is set, the core first generates a START condition, which is a falling edge of the data line while the clock line is high; if the core already holds the bus from an earlier command, this is a repeated START, for which it first releases the data line and then the clock line. If WR is set, the core sends the byte in TXR, most significant bit first, one bit per clock pulse, and then releases the data line for a ninth clock pulse and stores the level of the data line during that pulse in RxACK, so RxACK is 0 when the slave acknowledged the byte. If RD is set instead, the core releases the data line, receives eight bits, most significant bit first, into RXR, and then sends the acknowledge bit in a ninth clock pulse: it pulls the data line low if the ACK bit of the command is 0 and leaves it released if the ACK bit is 1. If STO is set, the core finally generates a STOP condition, which is a rising edge of the data line while the clock line is high, and then leaves both lines released. A command with STO alone generates only the STOP condition. The host never sets RD and WR together, never sets STA without RD or WR, and never writes a new command while one is in progress. When a command without STO has completed, the core keeps the clock line low and waits, for any length of time, for the next command. After reset, and while no transfer has been started, both lines are released.

TIP is 1 from the write of a command that has RD or WR set until that command has completed, including its STOP if it has one. IF is set when a command completes and when arbitration is lost, and it is cleared by a write to CR with IACK set to 1; IACK can be written on its own or together with a new command, and it is not a command by itself. The output `inta_o` is 1 when IF and IEN are both 1 and 0 otherwise. BUSY is 1 from a START condition on the bus until the next STOP condition on the bus, whichever device generated them. RXR holds the received byte once a command with RD has completed. The bits TIP, RxACK, AL and BUSY may take up to 2 clock cycles longer than IF to reach their final value when a command completes, `inta_o` may follow IF and IEN with a delay of up to 2 cycles, and BUSY may follow the bus with a delay of up to 8 cycles.

The bus timing is derived from PRER. Let P be PRER + 1, measured in `clk` cycles; the host guarantees that PRER is at least 3 and changes PRER only while EN is 0. Every low phase and every high phase of the clock line lasts at least P cycles. Within one command, as long as no slave stretches the clock, the time from one rising edge of the clock line to the next is at least 4P and at most 6P + 4 cycles. Except for START and STOP conditions the core changes `sda_o` only while the clock line is low, and at least P cycles before it releases `scl_o` for the next high phase. For a START, both lines have been high for at least P cycles before the data line falls, and the clock line stays high for at least P cycles after it. For a STOP, the data line is low at least P cycles before the clock line rises, and the clock line has been high for at least P cycles before the data line rises. A slave may stretch the clock by holding the clock line low after the core has released `scl_o`: the core must wait until `scl_i` is high and only then count the high phase, which must still last at least P cycles on the bus. A slave puts each data bit and its acknowledge bit on the data line within 1 cycle after the clock line falls and holds it until the clock line falls again, so the core must sample `sda_i` while the clock line is high. The inputs `scl_i` and `sda_i` change synchronously with `clk` and carry no glitches.

The core detects that it has lost arbitration in two cases. The first is when it has released `sda_o` to send a 1, either as a data bit of a written byte or as its own not-acknowledge after a read, and `sda_i` is 0 while the clock line is high. The second is when a STOP condition appears on the bus during a command and the core is not generating a STOP itself. When arbitration is lost the core releases both lines within 4 cycles and does not drive them again until a new command is written, abandons the command so that TIP becomes 0, and sets AL and IF. AL stays 1 until a command with STA is written, which clears it. The host clears EN only while no command is in progress. Reset puts all registers and status bits at their reset values and releases both lines.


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