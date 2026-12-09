"""cocotb testbench for i2c_slave -- identical for every (format, dialect, model) cell.

A bus-functional I2C master drives scl / sda_i and reads the wired-AND bus (master AND sda_o).
Everything is checked at the protocol level against a Python model of the register map; no internal
signal of the design is observed.

Master timing (in clk cycles): SCL low 60, SCL high 60; the master changes SDA 30 cycles after an SCL
falling edge and samples SDA 30 cycles after an SCL rising edge; START/STOP setup and hold are 60.

  T1  reset: SDA released
  T2  write 4 registers in one transaction; each output is updated by the end of its acknowledge bit
  T3  set the pointer, STOP, then read 4 registers back (ACK, ACK, ACK, NAK)
  T4  read-only registers 4..7 return the input pins; writes to them are acknowledged and ignored
  T5  repeated START: set pointer then read without a STOP in between
  T6  the pointer persists across transactions (read continues where the last one stopped)
  T7  another device address is not acknowledged and its data bytes are not written; SDA stays released
  T8  registers 8..255 read as 0, writes there are ignored, the pointer wraps from 255 to 0
  T9  glitches of 3 clk cycles on SCL (while low) and on SDA (while SCL is high) are ignored
  T10 random transactions
  T11 reset in the middle of a transaction, then normal operation
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge

Q = 30            # quarter of an SCL period, in clk cycles
DEV = 0x3C        # 7-bit device address
GLITCH = 3        # glitch length in clk cycles


class Bus:
    """Open-drain bus: the design sees scl and the AND of the master's SDA and its own sda_o."""

    def __init__(self, dut):
        self.dut = dut
        self.scl = 1
        self.sda = 1          # what the master drives (1 = released)

    def slave_sda(self, tag="bus"):
        v = self.dut.sda_o.value
        try:
            return int(v)
        except ValueError:
            raise AssertionError(f"{tag}: sda_o is X/Z ({v})") from None

    def line(self, tag="bus"):
        return self.sda & self.slave_sda(tag)

    async def run(self):
        while True:
            await FallingEdge(self.dut.clk)
            self.dut.scl.value = self.scl
            try:
                s = int(self.dut.sda_o.value)
            except ValueError:
                s = 1                      # before reset the design may drive X; the pull-up wins
            self.dut.sda_i.value = self.sda & s

    async def wait(self, n):
        await ClockCycles(self.dut.clk, n)


class Master:
    def __init__(self, dut, bus):
        self.dut, self.bus = dut, bus
        self.glitch = False

    async def start(self):
        b = self.bus
        if b.scl == 0:                     # repeated START: release SDA, then raise SCL
            b.sda = 1
            await b.wait(Q)
            b.scl = 1
        await b.wait(2 * Q)
        b.sda = 0
        await b.wait(2 * Q)
        b.scl = 0
        await b.wait(Q)

    async def stop(self, tag):
        b = self.bus
        b.sda = 0
        await b.wait(Q)
        b.scl = 1
        await b.wait(2 * Q)
        b.sda = 1
        await b.wait(2 * Q)
        assert b.line(tag) == 1, f"{tag}: SDA is held low by the slave after STOP"

    async def _scl_low_glitch(self):
        """A short high pulse on SCL in the middle of its low phase."""
        b = self.bus
        await b.wait(Q // 2)
        b.scl = 1
        await b.wait(GLITCH)
        b.scl = 0
        await b.wait(Q - Q // 2 - GLITCH)

    async def _sda_high_glitch(self, n):
        """n cycles of SCL high with a short inverted pulse on the master's SDA in the middle."""
        b = self.bus
        await b.wait(n // 2)
        b.sda ^= 1
        await b.wait(GLITCH)
        b.sda ^= 1
        await b.wait(n - n // 2 - GLITCH)

    async def write_bit(self, bit):
        b = self.bus
        b.sda = bit
        if self.glitch:
            await self._scl_low_glitch()
        else:
            await b.wait(Q)
        b.scl = 1
        if self.glitch:
            await self._sda_high_glitch(2 * Q)
        else:
            await b.wait(2 * Q)
        b.scl = 0
        await b.wait(Q)

    async def read_bit(self, tag):
        b = self.bus
        b.sda = 1
        if self.glitch:
            await self._scl_low_glitch()
        else:
            await b.wait(Q)
        b.scl = 1
        await b.wait(Q)
        v = b.line(tag)
        await b.wait(Q)
        b.scl = 0
        await b.wait(Q)
        return v

    async def write_byte(self, value, tag):
        """Send 8 bits MSB first; returns True if the slave acknowledged."""
        for i in range(7, -1, -1):
            await self.write_bit((value >> i) & 1)
        return await self.read_bit(tag) == 0

    async def read_byte(self, ack, tag):
        v = 0
        for _ in range(8):
            v = (v << 1) | await self.read_bit(tag)
        await self.write_bit(0 if ack else 1)
        return v


class Model:
    """Register map: 0..3 read/write, 4..7 read-only inputs, 8..255 read 0 and ignore writes."""

    def __init__(self):
        self.rw = [None] * 4
        self.ro = [0] * 4
        self.ptr = None

    def read(self):
        a = self.ptr
        self.ptr = (a + 1) & 0xFF
        return self.rw[a] if a < 4 else self.ro[a - 4] if a < 8 else 0

    def write(self, v):
        if self.ptr < 4:
            self.rw[self.ptr] = v
        self.ptr = (self.ptr + 1) & 0xFF


def out_regs(dut):
    return [dut.reg0_o, dut.reg1_o, dut.reg2_o, dut.reg3_o]


def check_outputs(dut, m, tag):
    for i, sig in enumerate(out_regs(dut)):
        if m.rw[i] is None:                # never written: value unspecified
            continue
        try:
            got = int(sig.value)
        except ValueError:
            raise AssertionError(f"{tag}: reg{i}_o is X/Z ({sig.value})") from None
        assert got == m.rw[i], f"{tag}: reg{i}_o=0x{got:02X} expected 0x{m.rw[i]:02X}"


def set_inputs(dut, m, values):
    m.ro = list(values)
    for sig, v in zip([dut.reg4_i, dut.reg5_i, dut.reg6_i, dut.reg7_i], values):
        sig.value = v


async def reset(dut, bus, tag):
    bus.scl, bus.sda = 1, 1
    dut.rst.value = 1
    await bus.wait(8)
    dut.rst.value = 0
    await bus.wait(60)
    assert bus.slave_sda(tag) == 1, f"{tag}: sda_o is not released after reset"


async def tx_write(dut, ms, m, ptr, data, tag, stop=True):
    """START, device address + W, pointer byte, data bytes, optional STOP."""
    await ms.start()
    assert await ms.write_byte(DEV << 1, tag), f"{tag}: device address (write) not acknowledged"
    assert await ms.write_byte(ptr, tag), f"{tag}: register address byte not acknowledged"
    m.ptr = ptr
    for i, d in enumerate(data):
        assert await ms.write_byte(d, tag), f"{tag}: data byte {i} not acknowledged"
        m.write(d)
        await ms.bus.wait(2)
        check_outputs(dut, m, f"{tag} after data byte {i}")
    if stop:
        await ms.stop(tag)
        check_outputs(dut, m, f"{tag} after STOP")


async def tx_read(dut, ms, m, n, tag):
    """START, device address + R, n bytes (the last one not acknowledged), STOP."""
    await ms.start()
    assert await ms.write_byte((DEV << 1) | 1, tag), f"{tag}: device address (read) not acknowledged"
    for i in range(n):
        want = m.read()
        got = await ms.read_byte(i < n - 1, tag)
        if want is not None:
            assert got == want, f"{tag}: read byte {i} = 0x{got:02X} expected 0x{want:02X}"
    await ms.stop(tag)
    check_outputs(dut, m, f"{tag} after STOP")


@cocotb.test(timeout_time=200, timeout_unit="ms")
async def test_i2c_slave(dut):
    random.seed(7)
    cocotb.start_soon(Clock(dut.clk, 20, "ns").start())
    bus = Bus(dut)
    ms = Master(dut, bus)
    m = Model()
    dut.rst.value = 0
    dut.scl.value = 1
    dut.sda_i.value = 1
    set_inputs(dut, m, [0x12, 0x34, 0x56, 0x78])
    cocotb.start_soon(bus.run())

    await reset(dut, bus, "T1 reset")

    await tx_write(dut, ms, m, 0x00, [0x89, 0xAB, 0xCD, 0xEF], "T2 write 4")

    await tx_write(dut, ms, m, 0x00, [], "T3 set pointer")
    await tx_read(dut, ms, m, 4, "T3 read back")

    await tx_write(dut, ms, m, 0x04, [], "T4 set pointer")
    await tx_read(dut, ms, m, 4, "T4 read inputs")
    await tx_write(dut, ms, m, 0x04, [0xFF, 0xFF, 0xFF, 0xFF], "T4 write read-only")
    set_inputs(dut, m, [0xA5, 0x5A, 0xC3, 0x3C])
    await bus.wait(4)
    await tx_write(dut, ms, m, 0x04, [], "T4 set pointer")
    await tx_read(dut, ms, m, 4, "T4 read inputs again")

    await tx_write(dut, ms, m, 0x01, [], "T5 set pointer", stop=False)
    await tx_read(dut, ms, m, 2, "T5 read after repeated START")

    await tx_read(dut, ms, m, 1, "T6 read at kept pointer")          # pointer was 3 -> reg3
    await tx_read(dut, ms, m, 2, "T6 read at kept pointer")          # 4, 5

    for other, rd in ((0x3D, 0), (0x1C, 0), (0x3D, 1)):              # T7
        tag = f"T7 device 0x{other:02X} {'read' if rd else 'write'}"
        await ms.start()
        assert not await ms.write_byte((other << 1) | rd, tag), f"{tag}: foreign address was acknowledged"
        if rd:
            got = await ms.read_byte(False, tag)
            assert got == 0xFF, f"{tag}: slave drove SDA during a foreign read (0x{got:02X})"
        else:
            for d in (0x00, 0x55):
                assert not await ms.write_byte(d, tag), f"{tag}: byte after a foreign address was acknowledged"
        await ms.stop(tag)
        check_outputs(dut, m, tag)
    await tx_write(dut, ms, m, 0x00, [], "T7 set pointer")
    await tx_read(dut, ms, m, 4, "T7 registers unchanged")

    await tx_write(dut, ms, m, 0x08, [0x77, 0x66], "T8 write unmapped")
    await tx_write(dut, ms, m, 0x08, [], "T8 set pointer")
    await tx_read(dut, ms, m, 2, "T8 read unmapped")
    await tx_write(dut, ms, m, 0xFE, [0x01, 0x02, 0x03, 0x04], "T8 write across wrap")
    await tx_write(dut, ms, m, 0xFE, [], "T8 set pointer")
    await tx_read(dut, ms, m, 5, "T8 read across wrap")

    ms.glitch = True                                                   # T9
    await tx_write(dut, ms, m, 0x02, [0x5A, 0xA5], "T9 write with glitches")
    await tx_write(dut, ms, m, 0x00, [], "T9 set pointer")
    await tx_read(dut, ms, m, 6, "T9 read with glitches")
    ms.glitch = False

    for i in range(12):                                                # T10
        tag = f"T10[{i}]"
        if random.random() < 0.3:
            set_inputs(dut, m, [random.randint(0, 255) for _ in range(4)])
            await bus.wait(4)
        ptr = random.choice([0, 1, 2, 3, 4, 6, 7, 8, 0xFD, 0xFF, random.randint(0, 255)])
        kind = random.choice("wwrR")
        if kind == "w":
            await tx_write(dut, ms, m, ptr, [random.randint(0, 255) for _ in range(random.randint(1, 4))], tag)
        else:
            await tx_write(dut, ms, m, ptr, [], tag, stop=(kind == "r"))
            await tx_read(dut, ms, m, random.randint(1, 5), tag)

    await ms.start()                                                   # T11
    assert await ms.write_byte(DEV << 1, "T11"), "T11: device address not acknowledged"
    for i in (0, 0, 1):                       # part of a byte, then reset with SCL low
        await ms.write_bit(i)
    dut.rst.value = 1
    await bus.wait(8)
    dut.rst.value = 0
    bus.sda = 1
    await bus.wait(Q)
    bus.scl = 1
    await bus.wait(60)
    assert bus.slave_sda("T11") == 1, "T11: sda_o is not released after reset"
    m.rw = [None] * 4                         # register contents after a reset are unspecified
    await tx_write(dut, ms, m, 0x00, [0x11, 0x22, 0x33, 0x44], "T11 write after reset")
    await tx_write(dut, ms, m, 0x02, [], "T11 set pointer")
    await tx_read(dut, ms, m, 4, "T11 read after reset")
