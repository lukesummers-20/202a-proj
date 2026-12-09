"""cocotb testbench for uart_fifo -- identical for every (format, dialect, model) cell.

The bench is a UART peer plus a parallel-side host. Everything is checked at the pins: frames on
txd_o are decoded and compared cycle by cycle with the 8N1 frame shape (10 bits of exactly 64 clk
cycles), frames are driven into rxd_i, and the FIFO flags / data port are compared with a model.
No internal signal of the design is observed.

  T1  reset: txd_o idle, both FIFOs empty, rts_o low
  T2  single bytes are transmitted as correct frames, starting within 4 bit periods of the write
  T3  cts_i = 1 holds transmission; the TX FIFO takes exactly 4 bytes (tx_full_o); order is kept
  T4  a stream of 12 bytes written whenever tx_full_o is 0 comes out complete and in order
  T5  cts_i raised during a frame: that frame completes, the next one waits
  T6  single received bytes appear at rx_data_o / rx_empty_o and are removed by rx_rd_i
  T7  4 back-to-back frames fill the RX FIFO: rts_o high, bytes read back in order
  T8  bytes received while the RX FIFO is full are dropped; reception resumes after reading
  T9  sender bit period 63 and 65 clk cycles, back-to-back frames, and arbitrary idle gaps
  T10 full duplex: random traffic in both directions at once
  T11 reset with data in both FIFOs and a frame in progress, then normal operation
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

BIT = 64          # clk cycles per bit
FRAME = 10 * BIT
DEPTH = 4


def val(sig, tag):
    v = sig.value
    try:
        return int(v)
    except ValueError:
        raise AssertionError(f"{tag}: {sig._name} is X/Z ({v})") from None


class TxMonitor:
    """Decodes txd_o. A frame starts at the first cycle txd_o is 0 while idle; from there every one of
    the 640 cycles must match start(0) / 8 data bits LSB first / stop(1), 64 cycles each."""

    def __init__(self, dut):
        self.dut = dut
        self.frames = []          # (byte, start_cycle, end_cycle)
        self.error = None
        self.enabled = True
        self.cycle = 0
        self.busy = False
        self.last_end = None

    def flush(self):
        self.busy = False
        self.frames.clear()
        self.error = None

    async def run(self):
        samples, start = [], 0
        while True:
            await RisingEdge(self.dut.clk)
            self.cycle += 1
            if not self.enabled or self.error:
                samples, self.busy = [], False
                continue
            try:
                v = int(self.dut.txd_o.value)
            except ValueError:
                self.error = f"txd_o is X/Z at cycle {self.cycle}"
                continue
            if not self.busy:
                if v == 1:
                    continue
                self.busy, samples, start = True, [], self.cycle
            samples.append(v)
            if len(samples) == FRAME:
                self.busy = False
                bits = [samples[i * BIT + BIT // 2] for i in range(10)]
                n = len(self.frames)
                if bits[9] != 1:
                    self.error = f"TX frame {n}: stop bit is 0 (framing error)"
                    continue
                for i in range(10):
                    seg = samples[i * BIT:(i + 1) * BIT]
                    if any(s != bits[i] for s in seg):
                        k = next(j for j, s in enumerate(seg) if s != bits[i])
                        self.error = (f"TX frame {n}: bit {i} of the frame is not held for exactly {BIT} clk cycles "
                                      f"(txd_o changes {i * BIT + k} cycles after the start of the start bit)")
                        break
                byte = sum(b << i for i, b in enumerate(bits[1:9]))
                self.frames.append((byte, start, self.cycle))
                self.last_end = self.cycle


class Host:
    def __init__(self, dut, mon):
        self.dut, self.mon = dut, mon
        self.taken = 0            # number of TX frames already consumed by expect_tx

    def ok(self, tag):
        assert self.mon.error is None, f"{tag}: {self.mon.error}"

    async def wait(self, n):
        await ClockCycles(self.dut.clk, n)

    # ---- parallel side ----
    async def tx_write(self, byte):
        self.dut.tx_data_i.value = byte
        self.dut.tx_wr_i.value = 1
        await self.wait(1)
        self.dut.tx_wr_i.value = 0
        self.dut.tx_data_i.value = 0
        await self.wait(1)

    async def tx_write_when_room(self, byte, tag, limit=40 * BIT):
        for _ in range(limit):
            if val(self.dut.tx_full_o, tag) == 0:
                break
            await self.wait(1)
        else:
            raise AssertionError(f"{tag}: tx_full_o stayed 1 for {limit} clk cycles")
        await self.tx_write(byte)
        await self.wait(1)

    async def rx_pop(self, tag):
        """rx_empty_o must be 0; returns rx_data_o and removes the byte."""
        assert val(self.dut.rx_empty_o, tag) == 0, f"{tag}: rx_empty_o is 1, a received byte was expected"
        d = val(self.dut.rx_data_o, tag)
        self.dut.rx_rd_i.value = 1
        await self.wait(1)
        self.dut.rx_rd_i.value = 0
        await self.wait(3)
        return d

    async def rx_wait_pop(self, tag, limit):
        for _ in range(limit):
            if val(self.dut.rx_empty_o, tag) == 0:
                return await self.rx_pop(tag)
            await self.wait(1)
        raise AssertionError(f"{tag}: rx_empty_o still 1 after {limit} clk cycles")

    # ---- serial side ----
    async def send(self, byte, bit=BIT, stop=None):
        """Drive one frame into rxd_i; `stop` is the length of the stop bit in clk cycles."""
        bits = [0] + [(byte >> i) & 1 for i in range(8)]
        for b in bits:
            self.dut.rxd_i.value = b
            await self.wait(bit)
        self.dut.rxd_i.value = 1
        await self.wait(bit if stop is None else stop)

    async def expect_tx(self, want, tag, limit):
        """Wait (at most `limit` cycles) until the next unconsumed TX frame is complete; check its byte."""
        for _ in range(limit):
            self.ok(tag)
            if len(self.mon.frames) > self.taken:
                break
            await self.wait(1)
        else:
            raise AssertionError(f"{tag}: no complete frame on txd_o within {limit} clk cycles")
        byte, start, end = self.mon.frames[self.taken]
        self.taken += 1
        assert byte == want, f"{tag}: transmitted byte 0x{byte:02X} expected 0x{want:02X}"
        return start, end

    async def expect_tx_silence(self, n, tag):
        for _ in range(n):
            await self.wait(1)
            self.ok(tag)
            assert not self.mon.busy and len(self.mon.frames) == self.taken, f"{tag}: unexpected frame on txd_o"


async def reset(dut, h, tag):
    h.mon.enabled = False
    dut.rst.value = 1
    dut.tx_wr_i.value = 0
    dut.rx_rd_i.value = 0
    dut.rxd_i.value = 1
    await h.wait(10)
    dut.rst.value = 0
    await h.wait(4)
    h.mon.flush()
    h.taken = 0
    h.mon.enabled = True
    for sig, want in ((dut.txd_o, 1), (dut.tx_full_o, 0), (dut.rx_empty_o, 1), (dut.rts_o, 0)):
        got = val(sig, tag)
        assert got == want, f"{tag}: {sig._name}={got} after reset, expected {want}"
    await h.expect_tx_silence(2 * BIT, tag)


@cocotb.test(timeout_time=400, timeout_unit="ms")
async def test_uart_fifo(dut):
    random.seed(11)
    cocotb.start_soon(Clock(dut.clk, 20, "ns").start())
    mon = TxMonitor(dut)
    h = Host(dut, mon)
    dut.rst.value = 0
    dut.rxd_i.value = 1
    dut.cts_i.value = 0
    dut.tx_data_i.value = 0
    dut.tx_wr_i.value = 0
    dut.rx_rd_i.value = 0
    mon.enabled = False
    cocotb.start_soon(mon.run())
    await h.wait(3)

    await reset(dut, h, "T1 reset")

    # T2 single bytes
    for i, b in enumerate((0x55, 0x00, 0xFF, 0xA7, 0x01, 0x80)):
        tag = f"T2[{i}] byte 0x{b:02X}"
        t0 = mon.cycle
        await h.tx_write(b)
        start, _ = await h.expect_tx(b, tag, 4 * BIT + FRAME + 8)
        assert start - t0 <= 4 * BIT, f"{tag}: start bit began {start - t0} clk cycles after the write (limit {4 * BIT})"
        await h.wait(random.randint(0, 2 * BIT))
    assert val(dut.tx_full_o, "T2") == 0, "T2: tx_full_o is 1 with an empty TX FIFO"

    # T3 cts hold + FIFO depth
    dut.cts_i.value = 1
    await h.wait(8)
    data = [0x11, 0x22, 0x33, 0x44]
    for i, b in enumerate(data):
        assert val(dut.tx_full_o, "T3") == 0, f"T3: tx_full_o is 1 with only {i} bytes in the TX FIFO"
        await h.tx_write(b)
        await h.wait(1)
    assert val(dut.tx_full_o, "T3") == 1, "T3: tx_full_o is 0 with 4 bytes in the TX FIFO (cts_i = 1)"
    await h.expect_tx_silence(14 * BIT, "T3 cts_i = 1")
    assert val(dut.tx_full_o, "T3") == 1, "T3: tx_full_o dropped while cts_i = 1"
    dut.cts_i.value = 0
    t0 = mon.cycle
    prev_end = None
    for i, b in enumerate(data):
        start, end = await h.expect_tx(b, f"T3 frame {i}", 4 * BIT + FRAME + 8)
        ref = t0 if prev_end is None else prev_end
        assert start - ref <= 4 * BIT, f"T3 frame {i}: start bit began {start - ref} clk cycles after it could (limit {4 * BIT})"
        if i == 0:
            assert val(dut.tx_full_o, "T3") == 0, "T3: tx_full_o still 1 after the first of 4 bytes was transmitted"
        prev_end = end
    await h.expect_tx_silence(4 * BIT, "T3 after 4 frames")

    # T4 stream
    data = [random.randint(0, 255) for _ in range(12)]

    async def writer():
        for i, b in enumerate(data):
            await h.tx_write_when_room(b, f"T4 write {i}")
    w = cocotb.start_soon(writer())
    prev_end = None
    for i, b in enumerate(data):
        start, end = await h.expect_tx(b, f"T4 frame {i}", 4 * BIT + FRAME + 8)
        if prev_end is not None:
            assert start - prev_end <= 4 * BIT, f"T4 frame {i}: {start - prev_end} idle clk cycles between frames with data waiting"
        prev_end = end
    await w
    await h.expect_tx_silence(4 * BIT, "T4 after stream")

    # T5 cts during a frame
    await h.tx_write(0xC3)
    await h.tx_write(0x3C)
    for _ in range(4 * BIT + 8):
        if mon.busy:
            break
        await h.wait(1)
    assert mon.busy, "T5: no start bit within 4 bit periods"
    await h.wait(4 * BIT)
    dut.cts_i.value = 1
    await h.expect_tx(0xC3, "T5 frame in progress when cts_i rose", FRAME)
    await h.expect_tx_silence(14 * BIT, "T5 cts_i = 1")
    dut.cts_i.value = 0
    await h.expect_tx(0x3C, "T5 frame after cts_i fell", 4 * BIT + FRAME + 8)

    # T6 single received bytes
    for i, b in enumerate((0x3D, 0x00, 0xFF, 0x80, 0x4E)):
        tag = f"T6[{i}] byte 0x{b:02X}"
        assert val(dut.rx_empty_o, tag) == 1, f"{tag}: rx_empty_o is 0 before anything was received"
        await h.send(b)
        await h.wait(2 * BIT)
        got = await h.rx_pop(tag)
        assert got == b, f"{tag}: rx_data_o=0x{got:02X} expected 0x{b:02X}"
        assert val(dut.rx_empty_o, tag) == 1, f"{tag}: rx_empty_o is 0 after the only byte was read"
        await h.wait(random.randint(0, 150))

    # T7 fill the RX FIFO
    data = [0xDE, 0xAD, 0xBE, 0xEF]
    for i, b in enumerate(data):
        assert val(dut.rts_o, "T7") == 0, f"T7: rts_o is 1 with {i} bytes in the RX FIFO"
        await h.send(b)
    await h.wait(2 * BIT)
    assert val(dut.rts_o, "T7") == 1, "T7: rts_o is 0 with 4 bytes in the RX FIFO"
    for i, b in enumerate(data):
        got = await h.rx_pop(f"T7 read {i}")
        assert got == b, f"T7 read {i}: rx_data_o=0x{got:02X} expected 0x{b:02X}"
        await h.wait(5)
        assert val(dut.rts_o, "T7") == 0, f"T7: rts_o still 1 after {i + 1} of 4 bytes were read"
    assert val(dut.rx_empty_o, "T7") == 1, "T7: rx_empty_o is 0 after 4 of 4 bytes were read"

    # T8 overflow
    data = [0x10, 0x20, 0x30, 0x40, 0x50, 0x60]
    for b in data:
        await h.send(b)
    await h.wait(2 * BIT)
    assert val(dut.rts_o, "T8") == 1, "T8: rts_o is 0 with a full RX FIFO"
    for i, b in enumerate(data[:4]):
        got = await h.rx_pop(f"T8 read {i}")
        assert got == b, f"T8 read {i}: rx_data_o=0x{got:02X} expected 0x{b:02X} (bytes received while full must be dropped)"
    assert val(dut.rx_empty_o, "T8") == 1, "T8: a byte received while the RX FIFO was full was kept"
    await h.send(0x77)
    await h.wait(2 * BIT)
    got = await h.rx_pop("T8 after overflow")
    assert got == 0x77, f"T8 after overflow: rx_data_o=0x{got:02X} expected 0x77"

    # T9 sender tolerance
    for bit in (63, 65):
        data = [random.randint(0, 255) for _ in range(8)] + [0x00, 0xFF, 0x55, 0xAA]

        async def sender(data=data, bit=bit):
            for b in data:
                await h.send(b, bit=bit)
        s = cocotb.start_soon(sender())
        for i, b in enumerate(data):
            got = await h.rx_wait_pop(f"T9 bit period {bit}, byte {i}", FRAME + 6 * BIT)
            assert got == b, f"T9 bit period {bit}, byte {i}: rx_data_o=0x{got:02X} expected 0x{b:02X}"
        await s
        await h.wait(2 * BIT)
        assert val(dut.rx_empty_o, "T9") == 1, f"T9 bit period {bit}: extra byte in the RX FIFO"
    data = [random.randint(0, 255) for _ in range(10)]

    async def sender2():
        for b in data:
            await h.send(b, bit=random.choice((63, 64, 65)), stop=BIT + random.randint(0, 200))
    s = cocotb.start_soon(sender2())
    for i, b in enumerate(data):
        got = await h.rx_wait_pop(f"T9 gaps, byte {i}", FRAME + 10 * BIT)
        assert got == b, f"T9 gaps, byte {i}: rx_data_o=0x{got:02X} expected 0x{b:02X}"
    await s

    # T10 full duplex
    txd = [random.randint(0, 255) for _ in range(16)]
    rxd = [random.randint(0, 255) for _ in range(16)]

    async def writer2():
        for i, b in enumerate(txd):
            await h.tx_write_when_room(b, f"T10 write {i}")
            await h.wait(random.randint(0, 300))

    async def sender3():
        for b in rxd:
            await h.send(b, stop=BIT + random.randint(0, 100))

    async def reader():
        for i, b in enumerate(rxd):
            got = await h.rx_wait_pop(f"T10 receive {i}", FRAME + 8 * BIT)
            assert got == b, f"T10 receive {i}: rx_data_o=0x{got:02X} expected 0x{b:02X}"
    tasks = [cocotb.start_soon(writer2()), cocotb.start_soon(sender3())]
    rd = cocotb.start_soon(reader())
    for i, b in enumerate(txd):
        await h.expect_tx(b, f"T10 transmit {i}", 4 * BIT + FRAME + 400)
    for t in tasks:
        await t
    await rd
    await h.wait(2 * BIT)
    await h.expect_tx_silence(2 * BIT, "T10 end")

    # T11 reset with data pending
    await h.send(0x99)
    await h.send(0x66)
    for b in (0x01, 0x02, 0x03):
        await h.tx_write(b)
    for _ in range(4 * BIT + 8):
        if mon.busy:
            break
        await h.wait(1)
    await h.wait(2 * BIT + 7)
    await reset(dut, h, "T11 reset")
    await h.expect_tx_silence(12 * BIT, "T11 after reset (TX FIFO must be cleared)")
    assert val(dut.rx_empty_o, "T11") == 1, "T11: RX FIFO not cleared by reset"
    await h.tx_write(0x5A)
    await h.expect_tx(0x5A, "T11 transmit after reset", 4 * BIT + FRAME + 8)
    await h.send(0xA5)
    await h.wait(2 * BIT)
    got = await h.rx_pop("T11 receive after reset")
    assert got == 0xA5, f"T11 receive after reset: rx_data_o=0x{got:02X} expected 0xA5"
    assert val(dut.rx_empty_o, "T11") == 1, "T11: extra byte in the RX FIFO"
    h.ok("end")
