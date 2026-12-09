"""cocotb testbench for spi_master -- identical for every (format, dialect, model) cell.

A WISHBONE bus master drives the register interface and an SPI slave model sits on sck_o / mosi_o /
miso_i. Everything is checked at the pins; no internal signal of the design is observed.

The slave model follows the selected mode (CPOL, CPHA): it samples mosi_o on the sampling edge of
sck_o, changes miso_i on the other edge, and records the clk cycle of every sck_o edge so that the
SCK half-period can be checked against the selected clock divider.

  T1  reset values of the registers and outputs
  T2  SPCR / SPER read back (MSTR always reads 1); nothing is transferred while disabled
  T3  one byte in each of the four SPI modes: data both ways, SCK timing, status flags, SPIF clear
  T4  four bytes written back to back: order on the wire, read FIFO full / empty, read order
  T5  every clock divider code 0000..0110
  T6  ICNT (SPIF after 3 transfers), interrupt output with SPIE, SPIF cleared only by writing bit 7
  T7  write FIFO full flag, write collision flag and its clear
  T8  clearing SPE flushes both FIFOs and clears SPIF / WCOL; sck_o low while disabled
  T9  random transfers in random modes
  T10 reset during a transfer, then normal operation
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

SPCR, SPSR, SPDR, SPER = 0, 1, 2, 3
SPIF, WCOL, WFFULL, WFEMPTY, RFFULL, RFEMPTY = 0x80, 0x40, 0x08, 0x04, 0x02, 0x01
# 4-bit rate code {SPER[1:0], SPCR[1:0]} -> clk_i cycles per sck_o period
DIV = {0b0000: 2, 0b0001: 4, 0b0010: 8, 0b0011: 32, 0b0100: 64, 0b0101: 16, 0b0110: 128}


def val(sig, tag):
    try:
        return int(sig.value)
    except ValueError:
        raise AssertionError(f"{tag}: {sig._name} is X/Z ({sig.value})") from None


class Slave:
    """SPI slave + SCK monitor, clocked on the falling edge of clk_i."""

    def __init__(self, dut):
        self.dut = dut
        self.cyc = 0
        self.armed = False
        self.err = None

    def arm(self, cpol, cpha, div):
        self.cpol, self.cpha, self.div = cpol, cpha, div
        self.prev = cpol
        self.edges, self.rx, self.txbits, self.p = [], [], [], 0
        self.sh, self.nb = 0, 0
        self.dut.miso_i.value = 1
        self.armed = True

    def disarm(self):
        self.armed = False
        self.dut.miso_i.value = 1

    def queue(self, data):
        for b in data:
            self.txbits += [(b >> i) & 1 for i in range(7, -1, -1)]
        if self.cpha == 0 and self.p < len(self.txbits):
            self.dut.miso_i.value = self.txbits[self.p]

    def _miso(self):
        self.dut.miso_i.value = self.txbits[self.p] if self.p < len(self.txbits) else 1

    async def run(self):
        while True:
            await FallingEdge(self.dut.clk_i)
            self.cyc += 1
            if not self.armed or self.err:
                continue
            try:
                s = int(self.dut.sck_o.value)
            except ValueError:
                self.err = "sck_o is X/Z"
                continue
            if s == self.prev:
                continue
            self.prev = s
            self.edges.append(self.cyc)
            leading = s != self.cpol
            if leading == (self.cpha == 0):          # sampling edge
                try:
                    bit = int(self.dut.mosi_o.value)
                except ValueError:
                    self.err = "mosi_o is X/Z at the sampling edge of sck_o"
                    continue
                self.sh, self.nb = (self.sh << 1) | bit, self.nb + 1
                if self.nb == 8:
                    self.rx.append(self.sh)
                    self.sh, self.nb = 0, 0
            if self.cpha == 0 and not leading:       # shifting edge
                self.p += 1
                self._miso()
            elif self.cpha == 1 and leading:
                self._miso()
                self.p += 1

    async def wait(self, n):
        target = self.cyc + n
        while self.cyc < target:
            await FallingEdge(self.dut.clk_i)

    async def wait_bytes(self, n):
        """Until 16*n sck edges were seen (or a generous timeout), plus the time the core may take to finish."""
        limit = self.cyc + n * 8 * self.div + 40 * n + 200
        while len(self.edges) < 16 * n and self.cyc < limit and not self.err:
            await FallingEdge(self.dut.clk_i)
        await self.wait(self.div // 2 + 8)

    def check(self, sent, tag):
        """`sent` = bytes written to SPDR since arm()/the last check()."""
        assert self.err is None, f"{tag}: {self.err}"
        n = len(sent)
        assert len(self.edges) == 16 * n, f"{tag}: saw {len(self.edges)} sck_o edges, expected {16 * n} for {n} byte(s)"
        assert self.prev == self.cpol, f"{tag}: sck_o does not idle at CPOL={self.cpol}"
        for b in range(n):
            e = self.edges[16 * b:16 * b + 16]
            gaps = [y - x for x, y in zip(e, e[1:])]
            assert all(g == self.div // 2 for g in gaps), \
                f"{tag}: byte {b}: clk cycles between sck_o edges {gaps}, expected all {self.div // 2}"
        assert self.rx == list(sent), \
            f"{tag}: slave received {[hex(x) for x in self.rx]} expected {[hex(x) for x in sent]}"
        self.edges, self.rx, self.txbits, self.p = [], [], [], 0


class Bus:
    """WISHBONE classic master: holds the cycle until ack_o is seen, then idles for at least a cycle."""

    def __init__(self, dut):
        self.dut = dut

    async def _cycle(self, adr, we, data, tag):
        d = self.dut
        await FallingEdge(d.clk_i)
        d.cyc_i.value, d.stb_i.value, d.adr_i.value, d.we_i.value, d.dat_i.value = 1, 1, adr, we, data
        for _ in range(4):
            await FallingEdge(d.clk_i)
            if val(d.ack_o, tag) == 1:
                break
        else:
            raise AssertionError(f"{tag}: no ack_o for a bus cycle (address {adr})")
        got = None if we else val(d.dat_o, tag)
        await FallingEdge(d.clk_i)          # the master samples ack_o at the rising edge in between
        d.cyc_i.value, d.stb_i.value, d.we_i.value = 0, 0, 0
        await FallingEdge(d.clk_i)
        assert val(d.ack_o, tag) == 0, f"{tag}: ack_o still 1 after the bus cycle ended"
        return got

    async def write(self, adr, data, tag="write"):
        await self._cycle(adr, 1, data, tag)

    async def read(self, adr, tag="read"):
        return await self._cycle(adr, 0, 0, tag)


async def expect(bus, adr, want, tag, mask=0xFF):
    got = await bus.read(adr, tag)
    assert got & mask == want & mask, f"{tag}: register {adr} = 0x{got:02X} expected 0x{want:02X} (mask 0x{mask:02X})"


async def setup(bus, slave, cpol, cpha, code, tag, spie=0, icnt=0):
    """Disable, program mode / rate / ICNT, enable, and arm the slave model."""
    slave.disarm()
    cr = (spie << 7) | (cpol << 3) | (cpha << 2) | (code & 3)
    await bus.write(SPCR, cr, tag)
    await bus.write(SPER, (icnt << 6) | (code >> 2), tag)
    await slave.wait(3)
    assert val(bus.dut.sck_o, tag) == 0, f"{tag}: sck_o is not 0 while the core is disabled"
    await bus.write(SPCR, cr | 0x40, tag)
    await slave.wait(4)
    assert val(bus.dut.sck_o, tag) == cpol, f"{tag}: sck_o does not idle at CPOL={cpol} after enabling"
    slave.arm(cpol, cpha, DIV[code])
    await expect(bus, SPSR, WFEMPTY | RFEMPTY, f"{tag} status after enable")


async def transfer(bus, slave, tx, rx, tag):
    """Write the bytes `tx` (at most 4) back to back, check the wire, read the bytes `rx` back."""
    slave.queue(rx)
    for b in tx:
        await bus.write(SPDR, b, tag)
    await slave.wait_bytes(len(tx))
    slave.check(tx, tag)
    for i, b in enumerate(rx):
        await expect(bus, SPDR, b, f"{tag} read byte {i}")


@cocotb.test(timeout_time=20, timeout_unit="ms")
async def test_spi_master(dut):
    random.seed(11)
    cocotb.start_soon(Clock(dut.clk_i, 10, "ns").start())
    slave, bus = Slave(dut), Bus(dut)
    dut.cyc_i.value, dut.stb_i.value, dut.we_i.value = 0, 0, 0
    dut.adr_i.value, dut.dat_i.value, dut.miso_i.value = 0, 0, 1
    dut.rst_i.value = 0
    cocotb.start_soon(slave.run())
    await slave.wait(4)
    dut.rst_i.value = 1
    await slave.wait(2)

    # T1
    assert val(dut.ack_o, "T1") == 0, "T1: ack_o is 1 after reset"
    assert val(dut.inta_o, "T1") == 0, "T1: inta_o is 1 after reset"
    await expect(bus, SPCR, 0x10, "T1 SPCR reset value")
    await expect(bus, SPSR, 0x05, "T1 SPSR reset value")
    await expect(bus, SPER, 0x00, "T1 SPER reset value")

    # T2
    await bus.write(SPCR, 0x2D, "T2")
    await expect(bus, SPCR, 0x3D, "T2 SPCR read back")
    await bus.write(SPER, 0xA5, "T2")
    await expect(bus, SPER, 0xA5, "T2 SPER read back")
    await bus.write(SPCR, 0x00, "T2")
    await expect(bus, SPCR, 0x10, "T2 MSTR reads 1")
    await bus.write(SPER, 0x00, "T2")
    slave.arm(0, 0, 4)
    await bus.write(SPDR, 0x5A, "T2")                     # disabled: must not be sent, FIFO stays empty
    await slave.wait(60)
    slave.check([], "T2 write while disabled")
    await expect(bus, SPSR, 0x05, "T2 SPSR while disabled")

    # T3
    for mode, (tx, rx) in enumerate([(0xA6, 0x3C), (0x59, 0xC5), (0x81, 0x7E), (0x36, 0x93)]):
        cpol, cpha = mode >> 1, mode & 1
        tag = f"T3 CPOL={cpol} CPHA={cpha}"
        await setup(bus, slave, cpol, cpha, 0b0001, tag)
        slave.queue([rx])
        await bus.write(SPDR, tx, tag)
        await slave.wait_bytes(1)
        slave.check([tx], tag)
        await expect(bus, SPSR, SPIF | WFEMPTY, f"{tag} status after the transfer")
        await expect(bus, SPDR, rx, f"{tag} received byte")
        await expect(bus, SPSR, SPIF | WFEMPTY | RFEMPTY, f"{tag} status after reading")
        await bus.write(SPSR, SPIF, tag)
        await expect(bus, SPSR, WFEMPTY | RFEMPTY, f"{tag} status after clearing SPIF")

    # T4
    await setup(bus, slave, 0, 0, 0b0010, "T4")
    tx, rx = [0x01, 0x80, 0xFF, 0x4D], [0xDE, 0xAD, 0xBE, 0xEF]
    slave.queue(rx)
    for b in tx:
        await bus.write(SPDR, b, "T4")
    await slave.wait_bytes(4)
    slave.check(tx, "T4 four bytes")
    await expect(bus, SPSR, SPIF | WFEMPTY | RFFULL, "T4 status with 4 received bytes")
    for i, b in enumerate(rx):
        await expect(bus, SPDR, b, f"T4 read byte {i}")
        await expect(bus, SPSR, WFEMPTY | (RFEMPTY if i == 3 else 0), f"T4 status after read {i}", mask=0x0F)
    await transfer(bus, slave, [0x77, 0x12], [0x21, 0x43], "T4 after emptying")

    # T5
    for code in sorted(DIV):
        mode = code % 4
        await setup(bus, slave, mode >> 1, mode & 1, code, f"T5 rate code {code:04b}")
        await transfer(bus, slave, [0xC0 | code, 0x35], [0x9A ^ code, 0x6C], f"T5 rate code {code:04b} (divide by {DIV[code]})")

    # T6
    await setup(bus, slave, 1, 1, 0b0000, "T6", icnt=2)
    await transfer(bus, slave, [0x11, 0x22], [0x33, 0x44], "T6 two of three")
    await expect(bus, SPSR, 0, "T6 SPIF after 2 of 3 transfers", mask=SPIF)
    assert val(dut.inta_o, "T6") == 0, "T6: inta_o is 1 with SPIE=0 and SPIF=0"
    await transfer(bus, slave, [0x55], [0x66], "T6 third")
    await expect(bus, SPSR, SPIF, "T6 SPIF after 3 transfers", mask=SPIF)
    assert val(dut.inta_o, "T6") == 0, "T6: inta_o is 1 with SPIE=0"
    await bus.write(SPCR, 0x80 | 0x40 | 0x0C, "T6")       # set SPIE while SPIF is set
    await slave.wait(3)
    assert val(dut.inta_o, "T6") == 1, "T6: inta_o is 0 with SPIE=1 and SPIF=1"
    await bus.write(SPSR, WCOL, "T6")                     # bit 7 not set: SPIF stays
    await expect(bus, SPSR, SPIF, "T6 SPIF after writing SPSR without bit 7", mask=SPIF)
    assert val(dut.inta_o, "T6") == 1, "T6: inta_o dropped although SPIF was not cleared"
    await bus.write(SPSR, SPIF, "T6")
    await slave.wait(3)
    assert val(dut.inta_o, "T6") == 0, "T6: inta_o is 1 after SPIF was cleared"
    await expect(bus, SPSR, 0, "T6 SPIF after clear", mask=SPIF)
    await transfer(bus, slave, [0x0F, 0xF0], [0xA1, 0xB2], "T6 next block, two of three")
    await expect(bus, SPSR, 0, "T6 SPIF after 2 of 3 transfers (second block)", mask=SPIF)
    await transfer(bus, slave, [0x3C], [0xC3], "T6 next block, third")
    await slave.wait(3)
    assert val(dut.inta_o, "T6") == 1, "T6: inta_o is 0 after the second block of 3 transfers"
    await expect(bus, SPSR, SPIF, "T6 SPIF after the second block", mask=SPIF)

    # T7
    await setup(bus, slave, 0, 0, 0b0110, "T7")           # divide by 128: one byte takes 1024 cycles
    await expect(bus, SPSR, 0, "T7 SPIF cleared by disabling", mask=SPIF)
    for b in (0x10, 0x20, 0x30, 0x40):
        await bus.write(SPDR, b, "T7")
    await slave.wait(6)
    await expect(bus, SPSR, 0, "T7 status with 3 bytes waiting", mask=WCOL | WFFULL | WFEMPTY)
    await bus.write(SPDR, 0x50, "T7")
    await expect(bus, SPSR, WFFULL, "T7 status with 4 bytes waiting", mask=WCOL | WFFULL | WFEMPTY)
    await bus.write(SPDR, 0x60, "T7")                     # write FIFO is full: write collision
    await expect(bus, SPSR, WCOL, "T7 WCOL after writing a full FIFO", mask=WCOL)
    await bus.write(SPSR, SPIF, "T7")                     # bit 6 not set: WCOL stays
    await expect(bus, SPSR, WCOL, "T7 WCOL after writing SPSR without bit 6", mask=WCOL)
    await bus.write(SPSR, WCOL, "T7")
    await expect(bus, SPSR, 0, "T7 WCOL after clear", mask=WCOL)

    # T8 (the T7 transfer is still running)
    slave.disarm()
    await bus.write(SPCR, 0x02, "T8")
    await slave.wait(3)
    assert val(dut.sck_o, "T8") == 0, "T8: sck_o is not 0 after the core was disabled"
    await expect(bus, SPSR, 0x05, "T8 SPSR after disabling")
    await setup(bus, slave, 0, 1, 0b0010, "T8")
    await slave.wait(200)
    slave.check([], "T8 nothing sent after the FIFOs were flushed")
    await transfer(bus, slave, [0xE7, 0x18, 0x99], [0x42, 0x24, 0x81], "T8 transfer after re-enable")
    await expect(bus, SPSR, SPIF | WFEMPTY | RFEMPTY, "T8 status")
    await bus.write(SPCR, 0x06, "T8")
    await expect(bus, SPSR, 0x05, "T8 SPSR after disabling with SPIF set")

    # T9
    for i in range(10):
        code = random.choice([0, 0, 1, 1, 2, 5])
        tag = f"T9[{i}]"
        await setup(bus, slave, random.getrandbits(1), random.getrandbits(1), code, tag)
        for j in range(random.randint(1, 2)):
            n = random.randint(1, 4)
            await transfer(bus, slave, [random.getrandbits(8) for _ in range(n)],
                           [random.getrandbits(8) for _ in range(n)], f"{tag}.{j}")

    # T10
    await setup(bus, slave, 1, 0, 0b0011, "T10", spie=1)
    await bus.write(SPDR, 0xAA, "T10")
    await bus.write(SPDR, 0xBB, "T10")
    await slave.wait(100)
    slave.disarm()
    await FallingEdge(dut.clk_i)
    dut.rst_i.value = 0
    await slave.wait(3)
    dut.rst_i.value = 1
    await slave.wait(3)
    assert val(dut.inta_o, "T10") == 0, "T10: inta_o is 1 after reset"
    await expect(bus, SPCR, 0x10, "T10 SPCR after reset")
    await expect(bus, SPSR, 0x05, "T10 SPSR after reset")
    await expect(bus, SPER, 0x00, "T10 SPER after reset")
    await setup(bus, slave, 0, 0, 0b0001, "T10")
    await transfer(bus, slave, [0x5C, 0xA3], [0x0E, 0xF1], "T10 transfer after reset")
