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

Design a UART with a 4-byte transmit FIFO, a 4-byte receive FIFO and simple flow-control signals. The module runs on the clock `clk` and has an active-high synchronous reset `rst`. The serial format is fixed: one start bit (0), eight data bits sent least significant bit first, one stop bit (1), no parity, and the line is 1 when idle. One bit lasts 64 `clk` cycles. The serial output is `txd_o` and the serial input is `rxd_i`. Transmission and reception are independent of each other and can happen at the same time.

On the transmit side, a host writes a byte by holding `tx_wr_i` at 1 with the byte on `tx_data_i` at a rising edge of `clk`; each such edge stores one byte in the transmit FIFO. The transmit FIFO holds up to 4 bytes and bytes are transmitted in the order they were written. The output `tx_full_o` is 1 exactly while the transmit FIFO holds 4 bytes, and it shows the new state in the `clk` cycle after a write. The host never writes while `tx_full_o` is 1. A byte is removed from the transmit FIFO at the moment its start bit begins on `txd_o`, so a byte that is being transmitted no longer counts toward the 4. Each frame on `txd_o` consists of the start bit, the eight data bits and the stop bit, and every one of these ten bits is held for exactly 64 `clk` cycles; `txd_o` is 1 whenever no frame is being sent. The input `cts_i` controls whether transmission may proceed. While `cts_i` is 0 and the transmit FIFO is not empty, the transmitter sends the bytes one frame after another: the start bit of a byte begins no later than 256 `clk` cycles after the latest of the edge at which the byte was written, the end of the stop bit of the previous frame, and the moment `cts_i` became 0. While `cts_i` is 1 the transmitter does not start a new frame, and the bytes stay in the transmit FIFO; a frame whose start bit has already begun is always completed normally. A new frame may still start during the first 4 `clk` cycles after `cts_i` changes from 0 to 1, but not later.

On the receive side, the device receives frames of the same format on `rxd_i`. The sender is not synchronous to `clk`: a start bit can begin at any time, the sender's bit period can be anywhere from 63 to 65 `clk` cycles (constant within a frame), and the start bit of the next frame may follow immediately after a single stop bit. Each received byte is stored in the receive FIFO, which holds up to 4 bytes, no later than 128 `clk` cycles after the end of the frame's stop bit. The output `rx_empty_o` is 1 while the receive FIFO is empty and 0 while it holds at least one byte. Whenever `rx_empty_o` is 0, `rx_data_o` shows the oldest byte in the receive FIFO without any request from the host. The host removes that byte by holding `rx_rd_i` at 1 at one rising edge of `clk`; within 2 `clk` cycles after that edge `rx_empty_o` and `rx_data_o` show the next byte or the empty state. The host never asserts `rx_rd_i` while `rx_empty_o` is 1, and the value of `rx_data_o` while the receive FIFO is empty is unspecified. If a frame is received while the receive FIFO already holds 4 bytes, the new byte is discarded and the 4 stored bytes are left unchanged; reception continues normally once the host has removed a byte. The output `rts_o` is 1 while the receive FIFO holds 4 bytes and 0 otherwise; it may follow the state of the FIFO with a delay of up to 4 `clk` cycles. The behaviour for a frame whose stop bit is 0 is unspecified, and `rxd_i` carries no glitches.

When `rst` is 1 at a rising edge of `clk`, both FIFOs are emptied and any frame being transmitted or received is abandoned. After reset `txd_o` is 1, `tx_full_o` is 0, `rx_empty_o` is 1 and `rts_o` is 0, and nothing is transmitted until a new byte is written. The reset is held for at least 8 `clk` cycles, and `rxd_i` is 1 during reset and for at least 128 `clk` cycles after it.


## Table description

Design the module described by the following tables.

**Interface**

| Signal | Dir | Width | Description |
|---|---|---|---|
| clk | in | 1 | system clock; all registers update on its rising edge |
| rst | in | 1 | synchronous reset, active high |
| rxd_i | in | 1 | serial data in; idle level 1; not synchronous to clk |
| txd_o | out | 1 | serial data out; 1 whenever no frame is being sent |
| cts_i | in | 1 | 1 = do not start a new transmit frame; 0 = transmission may proceed |
| rts_o | out | 1 | 1 while the receive FIFO holds 4 bytes, 0 otherwise |
| tx_data_i | in | 8 | byte to transmit |
| tx_wr_i | in | 1 | 1 at a rising edge of clk stores tx_data_i in the transmit FIFO (one byte per such edge) |
| tx_full_o | out | 1 | 1 exactly while the transmit FIFO holds 4 bytes |
| rx_data_o | out | 8 | oldest byte in the receive FIFO, shown without any request while rx_empty_o = 0 |
| rx_rd_i | in | 1 | 1 at a rising edge of clk removes the oldest byte from the receive FIFO |
| rx_empty_o | out | 1 | 1 while the receive FIFO is empty, 0 while it holds at least one byte |

**Serial frame format (same on txd_o and rxd_i)**

| Position in frame | Content | Level |
|---|---|---|
| 1 | start bit | 0 |
| 2 to 9 | data bits 0, 1, 2, 3, 4, 5, 6, 7 (least significant bit first) | value of the bit |
| 10 | stop bit | 1 |
| between frames | idle | 1 |
| parity | none | — |
| duration of one bit | 64 clk cycles | — |

**Storage**

| Element | Capacity | Order | A byte enters | A byte leaves |
|---|---|---|---|---|
| transmit FIFO | 4 bytes | first in, first out | at a rising edge of clk with tx_wr_i = 1 | at the moment its start bit begins on txd_o (a byte being transmitted no longer counts toward the 4) |
| receive FIFO | 4 bytes | first in, first out | when a frame has been received and the FIFO holds fewer than 4 bytes | at a rising edge of clk with rx_rd_i = 1 |

**Transmit rules**

| Rule | Condition | Action |
|---|---|---|
| T1 | rising edge of clk with tx_wr_i = 1 | tx_data_i is stored in the transmit FIFO; tx_full_o shows the new state in the following clk cycle |
| T2 | cts_i = 0, transmit FIFO not empty, no frame in progress | the oldest byte is removed from the transmit FIFO and its frame begins on txd_o |
| T3 | frame in progress | start bit, 8 data bits and stop bit are sent in order; each of the ten bits is held for exactly 64 clk cycles |
| T4 | cts_i = 1, no frame in progress | no new frame starts; the bytes stay in the transmit FIFO; txd_o = 1 |
| T5 | cts_i changes to 1 while a frame is in progress | the frame is completed normally; rule T4 applies afterwards |
| T6 | no frame in progress | txd_o = 1 |

**Receive rules**

| Rule | Condition | Action |
|---|---|---|
| R1 | a frame arrives on rxd_i and the receive FIFO holds fewer than 4 bytes | the byte is stored in the receive FIFO |
| R2 | a frame arrives on rxd_i and the receive FIFO holds 4 bytes | the new byte is discarded; the 4 stored bytes are unchanged; reception continues normally once a byte has been removed |
| R3 | receive FIFO holds at least one byte | rx_empty_o = 0 and rx_data_o = oldest byte |
| R4 | receive FIFO is empty | rx_empty_o = 1 |
| R5 | rising edge of clk with rx_rd_i = 1 | the oldest byte is removed; rx_empty_o and rx_data_o then show the next byte or the empty state |
| R6 | receive FIFO holds 4 bytes | rts_o = 1 |
| R7 | receive FIFO holds fewer than 4 bytes | rts_o = 0 |
| R8 | always | transmission and reception are independent and can happen at the same time |

**Reset (rst = 1 at a rising edge of clk)**

| Item | State after reset |
|---|---|
| transmit FIFO, receive FIFO | empty |
| frame being transmitted or received | abandoned |
| txd_o | 1 |
| tx_full_o | 0 |
| rx_empty_o | 1 |
| rts_o | 0 |
| transmission | nothing is transmitted until a new byte is written |

**Timing requirements**

| Parameter | Value |
|---|---|
| duration of every bit of a frame on txd_o | exactly 64 clk cycles |
| start of a byte's start bit while cts_i = 0 | no later than 256 clk cycles after the latest of: the edge at which the byte was written, the end of the stop bit of the previous frame, the moment cts_i became 0 |
| new frame after cts_i changes from 0 to 1 | may still start during the first 4 clk cycles after the change, not later |
| tx_full_o after a write | shows the new state in the clk cycle after the write |
| received byte stored in the receive FIFO | no later than 128 clk cycles after the end of the frame's stop bit |
| rx_empty_o and rx_data_o after a read | updated within 2 clk cycles after the edge with rx_rd_i = 1 |
| rts_o | may follow the state of the receive FIFO with a delay of up to 4 clk cycles |

**Environment guarantees**

| Parameter | Guarantee |
|---|---|
| bit period of the sender on rxd_i | anywhere from 63 to 65 clk cycles, constant within a frame |
| start of a frame on rxd_i | at any time (the sender is not synchronous to clk) |
| gap between frames on rxd_i | the start bit of the next frame may follow immediately after a single stop bit |
| glitches on rxd_i | none |
| tx_wr_i | never 1 while tx_full_o = 1 |
| rx_rd_i | never 1 while rx_empty_o = 1 |
| rst | held at 1 for at least 8 clk cycles |
| rxd_i around reset | 1 during reset and for at least 128 clk cycles after it |

**Unspecified behaviour**

| Situation | Behaviour |
|---|---|
| rx_data_o while the receive FIFO is empty | unspecified |
| frame on rxd_i whose stop bit is 0 | unspecified |


## Wave description

Design the module whose behavior is shown by the following timing diagrams (WaveDrom notation). `clk` is the system clock and `rst` is an active-high synchronous reset. Two column widths are used. In diagrams that draw `clk`, each column is one `clk` cycle; inputs are sampled at the rising edge that ends the column and outputs change just after that edge. In diagrams that do not draw `clk`, each column is one serial bit period unless the title says otherwise; a bit period is exactly 64 `clk` cycles on `txd_o` and 63 to 65 `clk` cycles on `rxd_i`. A break (`|`) stands for a stretch of time whose length is given in the caption.

**Diagram 1 — transmit frame for the byte 0xA5: start bit 0, eight data bits least significant bit first, stop bit 1, no parity; `txd_o` is 1 whenever no frame is being sent**

```wavedrom
{ "signal": [
  { "name": "cts_i",  "wave": "0.............." },
  { "name": "txd_o",  "wave": "1.0101001011..." },
  { "name": "bit",    "wave": "x.3444444445x..", "data": ["start","d0=1","d1=0","d2=1","d3=0","d4=0","d5=1","d6=0","d7=1","stop"] }
],
  "head": { "text": "every one of the ten bits of every frame is held for exactly 64 clk cycles" }
}
```

**Diagram 2 — writing bytes: each rising edge of `clk` with `tx_wr_i` = 1 stores one byte in the 4-byte transmit FIFO; with `cts_i` = 0 the start bit begins no later than 256 `clk` cycles after the write (the break), and the byte leaves the FIFO at the moment its start bit begins**

```wavedrom
{ "signal": [
  { "name": "clk",       "wave": "p....|..." },
  { "name": "cts_i",     "wave": "0....|..." },
  { "name": "tx_wr_i",   "wave": "010..|..." },
  { "name": "tx_data_i", "wave": "x=x..|...", "data": ["A"] },
  {},
  { "name": "FIFO holds", "wave": "=.=..|=..", "data": ["0 bytes","1 byte (A)","0 bytes"] },
  { "name": "txd_o",     "wave": "1....|0.." },
  { "name": "tx_full_o", "wave": "0....|..." }
],
  "head": { "text": "break: at most 256 clk cycles from the write edge to the start of the start bit of A; \"FIFO holds\" is not a port" }
}
```

**Diagram 3 — `tx_full_o` is 1 exactly while the transmit FIFO holds 4 bytes and shows the new state in the `clk` cycle after a write; while `cts_i` = 1 no frame starts and the bytes stay in the FIFO, however long it lasts**

```wavedrom
{ "signal": [
  { "name": "clk",       "wave": "p.........." },
  { "name": "cts_i",     "wave": "1.........." },
  { "name": "tx_wr_i",   "wave": "01.0.1010.." },
  { "name": "tx_data_i", "wave": "x==x.=x=x..", "data": ["A","B","C","D"] },
  {},
  { "name": "FIFO holds", "wave": "=.==..=.=..", "data": ["0","1","2","3","4"] },
  { "name": "tx_full_o", "wave": "0.......1.." },
  { "name": "txd_o",     "wave": "1.........." }
],
  "head": { "text": "the host never writes while tx_full_o is 1" }
}
```

**Diagram 4 — continuing Diagram 3 (FIFO holds A = 0x0F, B = 0xF0, C, D): after `cts_i` becomes 0 the bytes are sent in the order written, one frame after another; `tx_full_o` falls when the start bit of A begins**

```wavedrom
{ "signal": [
  { "name": "cts_i",     "wave": "1.0|..........|..........|." },
  { "name": "txd_o",     "wave": "1..|01...0...1|0....1....|0" },
  { "name": "frame",     "wave": "x..|3.........|4.........|5", "data": ["A = 0x0F","B = 0xF0","C ..."] },
  { "name": "FIFO holds", "wave": "=..|=.........|=.........|=", "data": ["4","3","2","1"] },
  { "name": "tx_full_o", "wave": "1..|0.........|..........|." }
],
  "head": { "text": "each break is at most 256 clk cycles: from cts_i becoming 0 to the first start bit, and from the end of one stop bit to the next start bit while a byte is waiting" }
}
```

**Diagram 5 — `cts_i` rises during a frame: the frame already started is completed normally, the next frame does not start until `cts_i` is 0 again (FIFO held X = 0x55 and Y = 0x33)**

```wavedrom
{ "signal": [
  { "name": "cts_i",     "wave": "0....1..........|.0.|..........." },
  { "name": "txd_o",     "wave": "1.01010101011...|...|0110011001." },
  { "name": "frame",     "wave": "x.3.........x...|...|4.........x", "data": ["X = 0x55","Y = 0x33"] },
  { "name": "FIFO holds", "wave": "==..............|...|=..........", "data": ["2","1 (Y stays in the FIFO)","0"] }
],
  "head": { "text": "first break: any length, txd_o stays 1; second break: at most 256 clk cycles. A new frame may still start during the first 4 clk cycles after cts_i changes from 0 to 1, but not later" }
}
```

**Diagram 6 — receive frame for the byte 0x4B on `rxd_i` (same format as transmit); the byte is in the 4-byte receive FIFO no later than 128 `clk` cycles after the end of the stop bit, and `rx_data_o` then shows it without any request**

```wavedrom
{ "signal": [
  { "name": "rxd_i",      "wave": "1.01101001011.|.." },
  { "name": "bit",        "wave": "x.3444444445x.|..", "data": ["start","d0=1","d1=1","d2=0","d3=1","d4=0","d5=0","d6=1","d7=0","stop"] },
  {},
  { "name": "rx_empty_o", "wave": "1...........x.|0." },
  { "name": "rx_data_o",  "wave": "x.............|=.", "data": ["0x4B"] }
],
  "head": { "text": "the sender is not synchronous to clk: the start bit can begin at any time and the sender's bit period is anywhere from 63 to 65 clk cycles (constant within a frame); rx_empty_o falls at the latest 128 clk cycles after the end of the stop bit (it may fall earlier, in the region marked x); rxd_i carries no glitches" }
}
```

**Diagram 7 — the start bit of the next frame may follow immediately after a single stop bit (0x4B then 0xF0, sender bit period anywhere from 63 to 65 `clk` cycles); both bytes are stored in order**

```wavedrom
{ "signal": [
  { "name": "rxd_i",      "wave": "1.01101001010000011111.|.." },
  { "name": "frame",      "wave": "x.3.........4.........x|..", "data": ["0x4B","0xF0"] },
  {},
  { "name": "FIFO holds", "wave": "=...........x=........x|=.", "data": ["0","1","2"] },
  { "name": "rx_empty_o", "wave": "1...........x0.........|.." },
  { "name": "rx_data_o",  "wave": "x...........x=.........|..", "data": ["0x4B"] }
],
  "head": { "text": "each byte is stored at the latest 128 clk cycles after the end of its stop bit (drawn one column after it); rx_data_o keeps showing the oldest byte" }
}
```

**Diagram 8 — reading: a rising edge of `clk` with `rx_rd_i` = 1 removes the oldest byte; `rx_empty_o` and `rx_data_o` show the next byte or the empty state within 2 `clk` cycles after that edge (drawn here with 1 cycle); the receive FIFO held P then Q**

```wavedrom
{ "signal": [
  { "name": "clk",        "wave": "p........" },
  { "name": "rx_rd_i",    "wave": "010..10.." },
  {},
  { "name": "FIFO holds", "wave": "=.=...=..", "data": ["2 (P, Q)","1 (Q)","0"] },
  { "name": "rx_data_o",  "wave": "=.x=..x..", "data": ["P","Q"] },
  { "name": "rx_empty_o", "wave": "0.....x1." }
],
  "head": { "text": "x: may show the old or the new state during these 2 cycles; rx_data_o is unspecified while the FIFO is empty; the host never asserts rx_rd_i while rx_empty_o is 1" }
}
```

**Diagram 9 — receive FIFO full (each column is one whole frame time, 10 bit periods): `rts_o` is 1 while the receive FIFO holds 4 bytes and 0 otherwise; a frame received while it holds 4 bytes is discarded and the 4 stored bytes are unchanged; reception continues normally once a byte has been removed**

```wavedrom
{ "signal": [
  { "name": "rxd_i",      "wave": "1====1=1....=1....", "data": ["A","B","C","D","E","F"] },
  { "name": "rx_rd_i",    "wave": "0.......hlhl..hlhl" },
  {},
  { "name": "FIFO holds", "wave": "=.====..=.=..==.=.", "data": ["0","A","A B","A B C","A B C D","B C D","C D","C D F","D F","F"] },
  { "name": "rx_data_o",  "wave": "x.=.....=.=...=.=.", "data": ["A","B","C","D","F"] },
  { "name": "rx_empty_o", "wave": "1.0..............." },
  { "name": "rts_o",      "wave": "0....1..0........." }
],
  "head": { "text": "E arrives while 4 bytes are stored and is dropped (the bytes read later are A, B, C, D, F); each rx_rd_i pulse is one clk cycle; rts_o may follow the state of the FIFO with a delay of up to 4 clk cycles" }
}
```

**Diagram 10 — transmission and reception are independent and can happen at the same time (0x0F being sent while 0x4B is received, with an arbitrary offset between the two)**

```wavedrom
{ "signal": [
  { "name": "txd_o", "wave": "1.01...0...1....." },
  { "name": "tx",    "wave": "x.3.........x....", "data": ["0x0F"] },
  {},
  { "name": "rxd_i", "wave": "1....01101001011.", "phase": 0.4 },
  { "name": "rx",    "wave": "x....4.........x.", "data": ["0x4B"], "phase": 0.4 }
],
  "head": { "text": "txd_o bits are exactly 64 clk cycles each regardless of what happens on rxd_i; the received byte is stored regardless of what is being transmitted" }
}
```

**Diagram 11 — reset: when `rst` is 1 at a rising edge of `clk` both FIFOs are emptied and any frame being transmitted or received is abandoned (here a frame was being sent and the receive FIFO was full)**

```wavedrom
{ "signal": [
  { "name": "clk",        "wave": "p.........|.." },
  { "name": "rst",        "wave": "01.......0|.." },
  { "name": "rxd_i",      "wave": "1.........|.." },
  {},
  { "name": "txd_o",      "wave": "0.1.......|.." },
  { "name": "tx_full_o",  "wave": "1.0.......|.." },
  { "name": "rx_empty_o", "wave": "0.1.......|.." },
  { "name": "rts_o",      "wave": "1.0.......|.." }
],
  "head": { "text": "rst is held for at least 8 clk cycles; rxd_i is 1 during reset and for at least 128 clk cycles after it; after reset nothing is transmitted (txd_o stays 1) until a new byte is written" }
}
```

**Diagram 12 — not specified: a frame on `rxd_i` whose stop bit is 0 (any behaviour is acceptable)**

```wavedrom
{ "signal": [
  { "name": "rxd_i",      "wave": "1.0========0.1." , "data": ["d0","d1","d2","d3","d4","d5","d6","d7"] },
  { "name": "rx_empty_o", "wave": "1...........x.." },
  { "name": "rx_data_o",  "wave": "x.............." }
]}
```


# Language requirements

Write the module in synthesizable SystemVerilog: use `logic` for all internal signals, `always_ff @(posedge clk)` for sequential logic, `always_comb` for combinational logic, and `typedef enum logic [...]` for any state machine states. Use `typedef struct packed` where a grouped record is natural. Do not use `reg`, `wire` (except where a net is required), `always @*`, or integer-coded states.

# Module header (use verbatim)

```systemverilog
module uart_fifo (
    input  logic       clk,        // system clock
    input  logic       rst,        // active-high synchronous reset
    input  logic       rxd_i,      // serial data in (idle 1)
    output logic       txd_o,      // serial data out (idle 1)
    input  logic       cts_i,      // 1 = do not start a new transmit frame
    output logic       rts_o,      // 1 = receive FIFO is full
    input  logic [7:0] tx_data_i,  // byte to transmit
    input  logic       tx_wr_i,    // write tx_data_i into the transmit FIFO
    output logic       tx_full_o,  // transmit FIFO is full
    output logic [7:0] rx_data_o,  // oldest received byte
    input  logic       rx_rd_i,    // remove the oldest received byte
    output logic       rx_empty_o  // receive FIFO is empty
);
```

Write the complete module now.