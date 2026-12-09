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