<!-- SYSTEM -->
You are an expert digital hardware designer. You will be given a specification for a synchronous hardware design and the exact header of its top-level module.

Rules:
- Output one complete design: the top-level module must begin with the given header verbatim and end with `endmodule`. You may split the design into additional helper modules of your own; if you do, define every one of them in the same file.
- Put all of the code in a single fenced code block. Do not include a testbench or explanations.
- The design must be synthesizable for an FPGA: no delays (#), no initial blocks for logic, no latches, no `always @*`-driven state, no non-synthesizable system tasks.
- Do not rename, reorder, or add ports on the top-level module.

<!-- USER -->
# Specification

Design a UART with a 4-byte transmit FIFO, a 4-byte receive FIFO and simple flow-control signals. The module runs on the clock `clk` and has an active-high synchronous reset `rst`. The serial format is fixed: one start bit (0), eight data bits sent least significant bit first, one stop bit (1), no parity, and the line is 1 when idle. One bit lasts 64 `clk` cycles. The serial output is `txd_o` and the serial input is `rxd_i`. Transmission and reception are independent of each other and can happen at the same time.

On the transmit side, a host writes a byte by holding `tx_wr_i` at 1 with the byte on `tx_data_i` at a rising edge of `clk`; each such edge stores one byte in the transmit FIFO. The transmit FIFO holds up to 4 bytes and bytes are transmitted in the order they were written. The output `tx_full_o` is 1 exactly while the transmit FIFO holds 4 bytes, and it shows the new state in the `clk` cycle after a write. The host never writes while `tx_full_o` is 1. A byte is removed from the transmit FIFO at the moment its start bit begins on `txd_o`, so a byte that is being transmitted no longer counts toward the 4. Each frame on `txd_o` consists of the start bit, the eight data bits and the stop bit, and every one of these ten bits is held for exactly 64 `clk` cycles; `txd_o` is 1 whenever no frame is being sent. The input `cts_i` controls whether transmission may proceed. While `cts_i` is 0 and the transmit FIFO is not empty, the transmitter sends the bytes one frame after another: the start bit of a byte begins no later than 256 `clk` cycles after the latest of the edge at which the byte was written, the end of the stop bit of the previous frame, and the moment `cts_i` became 0. While `cts_i` is 1 the transmitter does not start a new frame, and the bytes stay in the transmit FIFO; a frame whose start bit has already begun is always completed normally. A new frame may still start during the first 4 `clk` cycles after `cts_i` changes from 0 to 1, but not later.

On the receive side, the device receives frames of the same format on `rxd_i`. The sender is not synchronous to `clk`: a start bit can begin at any time, the sender's bit period can be anywhere from 63 to 65 `clk` cycles (constant within a frame), and the start bit of the next frame may follow immediately after a single stop bit. Each received byte is stored in the receive FIFO, which holds up to 4 bytes, no later than 128 `clk` cycles after the end of the frame's stop bit. The output `rx_empty_o` is 1 while the receive FIFO is empty and 0 while it holds at least one byte. Whenever `rx_empty_o` is 0, `rx_data_o` shows the oldest byte in the receive FIFO without any request from the host. The host removes that byte by holding `rx_rd_i` at 1 at one rising edge of `clk`; within 2 `clk` cycles after that edge `rx_empty_o` and `rx_data_o` show the next byte or the empty state. The host never asserts `rx_rd_i` while `rx_empty_o` is 1, and the value of `rx_data_o` while the receive FIFO is empty is unspecified. If a frame is received while the receive FIFO already holds 4 bytes, the new byte is discarded and the 4 stored bytes are left unchanged; reception continues normally once the host has removed a byte. The output `rts_o` is 1 while the receive FIFO holds 4 bytes and 0 otherwise; it may follow the state of the FIFO with a delay of up to 4 `clk` cycles. The behaviour for a frame whose stop bit is 0 is unspecified, and `rxd_i` carries no glitches.

When `rst` is 1 at a rising edge of `clk`, both FIFOs are emptied and any frame being transmitted or received is abandoned. After reset `txd_o` is 1, `tx_full_o` is 0, `rx_empty_o` is 1 and `rts_o` is 0, and nothing is transmitted until a new byte is written. The reset is held for at least 8 `clk` cycles, and `rxd_i` is 1 during reset and for at least 128 `clk` cycles after it.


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