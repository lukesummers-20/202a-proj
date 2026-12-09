"""cocotb testbench for i2c_master -- identical for every (format, dialect, model) cell.

A WISHBONE-style bus master programs the registers; an I2C slave model (7-bit address 0x51) and a bus
monitor sit on the open-drain lines (line = AND of the design's output and the model's output).
Everything is checked at the pins and through the registers; no internal signal is observed.

The monitor logs START / STOP conditions and every byte with its acknowledge bit, and checks the bus
timing against the prescale value (P = PRER + 1 clk cycles; the checks allow 2 cycles of slack on the
minimum times the specification gives).

  T1  reset values, lines released
  T2  register read back; a command written while the core is disabled is ignored
  T3  write transfer (START, address, 3 data bytes, STOP): bus log, RxACK, TIP, IF, BUSY, bit rate
  T4  read transfer: 3 bytes, ACK / ACK / NACK, RXR contents
  T5  repeated START (write a byte, then read without STOP)
  T6  address not acknowledged -> RxACK = 1, then a STOP-only command; data byte not acknowledged
  T7  interrupt output follows IF & IEN
  T8  clock stretching by the slave on every bit
  T9  prescale values (PRER = 3, 4, 15, 0x0103), bit rate checked
  T10 arbitration lost on a data bit (SDA low while the core sends 1), recovery
  T11 arbitration lost on a foreign STOP during a read, recovery
  T12 random transfers with random stretching
  T13 reset during a transfer, then normal operation

Relaxed 2026-12-09 (after the first Haiku/Sonnet runs): the SCL high phase spanning a bus-idle period is
no longer timed, and command completion is given 70000 extra clk cycles. Neither limit is in the spec.
"""
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

PRER_LO, PRER_HI, CTR, TXR, RXR, CR, SR = 0, 1, 2, 3, 3, 4, 4
STA, STO, RD, WR, NACK, IACK = 0x80, 0x40, 0x20, 0x10, 0x08, 0x01
RXACK, BUSY, AL, TIP, IF = 0x80, 0x40, 0x20, 0x02, 0x01
DEV = 0x51
SLACK = 2


def val(sig, tag):
    try:
        return int(sig.value)
    except ValueError:
        raise AssertionError(f"{tag}: {sig._name} is X/Z ({sig.value})") from None


class I2C:
    """Open-drain bus, slave model and timing monitor; evaluated on every falling edge of clk."""

    def __init__(self, dut):
        self.dut = dut
        self.cyc = 0
        self.P = 4
        self.active = False            # monitor on (after reset)
        self.err = None
        self.reset_model()

    def reset_model(self):
        self.s_scl, self.s_sda, self.x_sda = 1, 1, 1
        self.scl, self.sda, self.sda_o = 1, 1, 1
        self.t_rise = self.t_fall = self.t_sdao = self.t_start = -10**6
        self.prev_rise = None
        self.state, self.nb, self.sh = "idle", 0, 0
        self.log, self.tx, self.rx_nack_at = [], [], None
        self.stretch, self.hold = 0.0, 0
        self.rate_check = False
        self.kill_bit = None           # T10: pull SDA low from this data bit on
        self.stop_bit = None           # T11: foreign STOP in this bit of a read byte
        self.stop_timer = 0
        self.foreign = False
        self.nrx = 0
        self.bits = 0                  # SCL pulses since the last START
        self.idle_high = True          # SCL has not fallen since reset / the last STOP

    def fail(self, msg):
        if self.err is None:
            self.err = f"{msg} (clk cycle {self.cyc}, P={self.P})"

    def ok(self, tag):
        assert self.err is None, f"{tag}: {self.err}"

    def take_log(self):
        log, self.log = self.log, []
        return log

    # ---- slave model ----
    def on_start(self):
        self.state, self.nb, self.sh, self.s_sda = "addr", 0, 0, 1
        self.log.append("S")

    def on_stop(self):
        self.state, self.s_sda = "idle", 1
        self.idle_high = True
        self.log.append("P")

    def on_rise(self, bit):
        if self.state in ("addr", "rx", "tx"):
            if self.nb < 8:
                self.sh = ((self.sh << 1) | bit) & 0xFF
                self.nb += 1
                if self.state == "tx" and self.stop_bit is not None and self.nb - 1 == self.stop_bit:
                    self.stop_timer, self.stop_bit, self.foreign = 3, None, True
            else:
                self.ackbit = bit
                self.nb = 9

    def load_tx(self):
        self.cur = self.tx.pop(0) if self.tx else 0xFF
        self.nb, self.sh = 0, 0
        self.s_sda = (self.cur >> 7) & 1
        if self.stop_bit == 0:
            self.s_sda = 0

    def on_fall(self):
        st = self.state
        if st in ("addr", "rx"):
            if st == "rx" and self.kill_bit is not None and self.nb == self.kill_bit:
                self.x_sda, self.kill_bit, self.foreign = 0, None, True
            if self.nb == 8:
                if st == "addr":
                    ack = (self.sh >> 1) == DEV
                else:
                    ack = self.rx_nack_at is None or self.nrx != self.rx_nack_at
                self.s_sda = 0 if ack else 1
            elif self.nb == 9:
                self.s_sda = 1
                self.log.append(("A" if st == "addr" else "W", self.sh, self.ackbit))
                if st == "addr":
                    self.nrx = 0
                    if self.ackbit:
                        self.state = "ign"
                    elif self.sh & 1:
                        self.state = "tx"
                        self.load_tx()
                    else:
                        self.state, self.nb, self.sh = "rx", 0, 0
                else:
                    self.nrx += 1
                    self.nb, self.sh = 0, 0
        elif st == "tx":
            if 1 <= self.nb <= 7:
                self.s_sda = (self.cur >> (7 - self.nb)) & 1
                if self.stop_bit == self.nb:
                    self.s_sda = 0
            elif self.nb == 8:
                self.s_sda = 1
            elif self.nb == 9:
                self.log.append(("R", self.sh, self.ackbit))
                if self.ackbit:
                    self.state, self.s_sda = "ign", 1
                else:
                    self.load_tx()
        if self.stretch and random.random() < self.stretch:
            self.hold = random.randint(1, 8 * self.P)      # often longer than the core's own low phase
            self.s_scl = 0

    # ---- bus + monitor ----
    async def run(self):
        d = self.dut
        while True:
            await FallingEdge(d.clk)
            self.cyc += 1
            try:
                so, do = int(d.scl_o.value), int(d.sda_o.value)
            except ValueError:
                if self.active:
                    self.fail("scl_o / sda_o is X/Z")
                so, do = 1, 1
            if self.hold:
                self.hold -= 1
                if self.hold == 0:
                    self.s_scl = 1
            if self.stop_timer:
                self.stop_timer -= 1
                if self.stop_timer == 0:
                    self.s_sda = 1
            if do != self.sda_o:
                self.sda_o, self.t_sdao = do, self.cyc
            scl, sda = so & self.s_scl, do & self.s_sda & self.x_sda
            pscl, psda = self.scl, self.sda
            self.scl, self.sda = scl, sda
            if self.active and not self.err:
                P, t = self.P, self.cyc
                chk = not self.foreign
                if pscl and scl and psda != sda:
                    if not sda:                                   # START
                        if chk and t - self.t_rise < P - SLACK:
                            self.fail(f"START: SDA fell {t - self.t_rise} cycles after SCL rose, minimum {P}")
                        self.t_start, self.prev_rise, self.bits = t, None, 0
                        self.on_start()
                    else:                                         # STOP
                        if chk and t - self.t_rise < P - SLACK:
                            self.fail(f"STOP: SDA rose {t - self.t_rise} cycles after SCL rose, minimum {P}")
                        self.prev_rise = None
                        self.on_stop()
                elif scl and not pscl:                            # SCL rising
                    if chk and t - self.t_fall < P - SLACK:
                        self.fail(f"SCL low for {t - self.t_fall} cycles, minimum {P}")
                    if chk and t - self.t_sdao < P - SLACK:
                        self.fail(f"sda_o changed {t - self.t_sdao} cycles before SCL rose, minimum {P}")
                    if chk and self.rate_check and self.prev_rise is not None and self.state != "idle":
                        per = t - self.prev_rise
                        if not 4 * P <= per <= 6 * P + 4:
                            self.fail(f"SCL period {per} cycles, expected {4 * P}..{6 * P + 4}")
                    self.prev_rise = self.t_rise = t
                    self.bits += 1
                    if self.bits % 9 == 0:                        # the gap between two commands is not timed
                        self.prev_rise = None
                    self.on_rise(sda)
                elif pscl and not scl:                            # SCL falling
                    # The high phase that spans a bus-idle period is not timed: it began under the previous
                    # transfer (possibly with another PRER), and the specification does not forbid a core
                    # from pulling SCL low before a first START. START setup/hold are still checked.
                    if chk and not self.idle_high and t - self.t_rise < P - SLACK:
                        self.fail(f"SCL high for {t - self.t_rise} cycles, minimum {P}")
                    self.idle_high = False
                    if chk and t - self.t_start < P - SLACK:
                        self.fail(f"START: SCL fell {t - self.t_start} cycles after SDA fell, minimum {P}")
                    self.t_fall = t
                    self.on_fall()
            d.scl_i.value = so & self.s_scl
            d.sda_i.value = do & self.s_sda & self.x_sda

    async def wait(self, n):
        target = self.cyc + n
        while self.cyc < target:
            await FallingEdge(self.dut.clk)


class Bus:
    """Bus master: holds the cycle until ack_o is seen, then idles for at least a cycle."""

    def __init__(self, dut):
        self.dut = dut

    async def _cycle(self, adr, we, data, tag):
        d = self.dut
        await FallingEdge(d.clk)
        d.cyc_i.value, d.stb_i.value, d.adr_i.value, d.we_i.value, d.dat_i.value = 1, 1, adr, we, data
        for _ in range(4):
            await FallingEdge(d.clk)
            if val(d.ack_o, tag) == 1:
                break
        else:
            raise AssertionError(f"{tag}: no ack_o for a bus cycle (address {adr})")
        got = None if we else val(d.dat_o, tag)
        await FallingEdge(d.clk)
        d.cyc_i.value, d.stb_i.value, d.we_i.value = 0, 0, 0
        await FallingEdge(d.clk)
        assert val(d.ack_o, tag) == 0, f"{tag}: ack_o still 1 after the bus cycle ended"
        return got

    async def write(self, adr, data, tag="write"):
        await self._cycle(adr, 1, data, tag)

    async def read(self, adr, tag="read"):
        return await self._cycle(adr, 0, 0, tag)


class Host:
    def __init__(self, dut, bus, i2c):
        self.dut, self.bus, self.i2c = dut, bus, i2c

    async def expect(self, adr, want, tag, mask=0xFF):
        got = await self.bus.read(adr, tag)
        assert got & mask == want & mask, f"{tag}: register {adr} = 0x{got:02X} expected 0x{want:02X} (mask 0x{mask:02X})"

    async def enable(self, prer, tag, ien=0):
        await self.bus.write(CTR, 0x00, tag)
        await self.bus.write(PRER_LO, prer & 0xFF, tag)
        await self.bus.write(PRER_HI, prer >> 8, tag)
        self.i2c.P = prer + 1
        await self.bus.write(CTR, 0x80 | (ien << 6), tag)

    async def wait_if(self, tag, limit=None):
        """Poll SR until IF = 1; returns SR."""
        end = self.i2c.cyc + (limit or 300 * self.i2c.P + 1500 + 70000)   # no start deadline is specified: allow a full 16-bit prescaler period
        while True:
            sr = await self.bus.read(SR, tag)
            if sr & IF:
                # the other status bits may settle up to 2 cycles after IF: read once more
                return await self.bus.read(SR, tag)
            self.i2c.ok(tag)
            assert self.i2c.cyc < end, f"{tag}: IF not set (command did not complete), SR=0x{sr:02X}"

    async def cmd(self, bits, tag, data=None, check_tip=True):
        """Clear IF, optionally load TXR, issue a command, wait for completion; returns SR."""
        if data is not None:
            await self.bus.write(TXR, data, tag)
        if random.random() < 0.5:
            await self.bus.write(CR, IACK, tag)
            await self.bus.write(CR, bits, tag)
        else:
            await self.bus.write(CR, bits | IACK, tag)
        sr = await self.bus.read(SR, tag)
        if check_tip and bits & (RD | WR):
            assert sr & (TIP | IF) == TIP, f"{tag}: SR=0x{sr:02X} right after the command was written, expected TIP=1, IF=0"
        sr = await self.wait_if(tag)
        self.i2c.ok(tag)
        assert not sr & TIP, f"{tag}: TIP still 1 when IF is set (SR=0x{sr:02X})"
        assert not sr & AL, f"{tag}: AL set without a conflict (SR=0x{sr:02X})"
        if not bits & STO:
            assert self.i2c.scl == 0 and val(self.dut.scl_o, tag) == 0, f"{tag}: SCL not held low after a command without STOP"
        return sr

    async def write_xfer(self, addr, data, tag, stop=True, expect_ack=True):
        """START + address(W) + data bytes (+ STOP with the last byte). Returns the expected bus log."""
        want = ["S"]
        n = len(data)
        sr = await self.cmd(STA | WR | (STO if stop and n == 0 else 0), f"{tag} address", data=addr << 1)
        ack = 0 if addr == DEV else 1
        assert (sr & RXACK != 0) == bool(ack), f"{tag}: RxACK={sr >> 7} after the address byte, expected {ack}"
        want.append(("A", addr << 1, ack))
        for i, b in enumerate(data):
            last = i == n - 1
            sr = await self.cmd(WR | (STO if stop and last else 0), f"{tag} data byte {i}", data=b)
            nack = int(self.i2c.rx_nack_at == i) if ack == 0 else 1
            assert (sr & RXACK != 0) == bool(nack), f"{tag}: RxACK={sr >> 7} after data byte {i}, expected {nack}"
            if ack == 0:
                want.append(("W", b, nack))
        if stop:
            want.append("P")
        return want

    async def read_xfer(self, data, tag, stop=True):
        """START + address(R) + len(data) bytes read (ACK, ..., NACK) + STOP."""
        self.i2c.tx = list(data)
        want = ["S", ("A", (DEV << 1) | 1, 0)]
        sr = await self.cmd(STA | WR, f"{tag} address", data=(DEV << 1) | 1)
        assert not sr & RXACK, f"{tag}: RxACK=1 after the address byte"
        for i, b in enumerate(data):
            last = i == len(data) - 1
            await self.cmd(RD | (NACK if last else 0) | (STO if stop and last else 0), f"{tag} read byte {i}")
            await self.expect(RXR, b, f"{tag} RXR after read byte {i}")
            want.append(("R", b, 1 if last else 0))
        if stop:
            want.append("P")
        return want

    async def check_log(self, want, tag, busy=0):
        self.i2c.ok(tag)
        got = self.i2c.take_log()
        assert got == want, f"{tag}: bus activity {got} expected {want}"
        await self.i2c.wait(8)
        await self.expect(SR, BUSY if busy else 0, f"{tag} BUSY", mask=BUSY)
        if not busy:
            assert self.i2c.scl == 1 and self.i2c.sda == 1, f"{tag}: bus lines not released after STOP"


async def do_reset(dut, i2c, n=3):
    i2c.active = False
    await FallingEdge(dut.clk)
    dut.rst.value = 1
    dut.cyc_i.value, dut.stb_i.value, dut.we_i.value = 0, 0, 0
    await i2c.wait(n)
    dut.rst.value = 0
    i2c.reset_model()
    await i2c.wait(4)
    i2c.active = True


@cocotb.test(timeout_time=60, timeout_unit="ms")
async def test_i2c_master(dut):
    random.seed(5)
    cocotb.start_soon(Clock(dut.clk, 10, "ns").start())
    i2c, bus = I2C(dut), Bus(dut)
    h = Host(dut, bus, i2c)
    dut.rst.value = 0
    dut.cyc_i.value, dut.stb_i.value, dut.we_i.value, dut.adr_i.value, dut.dat_i.value = 0, 0, 0, 0, 0
    dut.scl_i.value, dut.sda_i.value = 1, 1
    cocotb.start_soon(i2c.run())
    await do_reset(dut, i2c)

    # T1
    assert val(dut.scl_o, "T1") == 1 and val(dut.sda_o, "T1") == 1, "T1: bus lines not released after reset"
    assert val(dut.inta_o, "T1") == 0, "T1: inta_o is 1 after reset"
    await h.expect(PRER_LO, 0xFF, "T1 PRER low reset value")
    await h.expect(PRER_HI, 0xFF, "T1 PRER high reset value")
    await h.expect(CTR, 0x00, "T1 CTR reset value")
    await h.expect(SR, 0x00, "T1 SR reset value")

    # T2
    await bus.write(PRER_LO, 0x34, "T2")
    await bus.write(PRER_HI, 0x12, "T2")
    await h.expect(PRER_LO, 0x34, "T2 PRER low read back")
    await h.expect(PRER_HI, 0x12, "T2 PRER high read back")
    await bus.write(CTR, 0x40, "T2")
    await h.expect(CTR, 0x40, "T2 CTR read back", mask=0xC0)
    await bus.write(CTR, 0x00, "T2")
    await bus.write(PRER_LO, 0x03, "T2")
    await bus.write(PRER_HI, 0x00, "T2")
    await bus.write(TXR, 0xA2, "T2")
    await bus.write(CR, STA | WR, "T2")                    # disabled: ignored
    await i2c.wait(200)
    assert i2c.take_log() == [] and i2c.scl == 1 and i2c.sda == 1, "T2: bus activity while the core is disabled"
    await h.expect(SR, 0x00, "T2 SR after a command written while disabled")

    # T3
    await h.enable(7, "T3")
    i2c.rate_check = True
    await bus.write(TXR, DEV << 1, "T3")
    await bus.write(CR, STA | WR, "T3")
    sr = await bus.read(SR, "T3")
    assert sr & (TIP | IF) == TIP, f"T3: SR=0x{sr:02X} right after the command, expected TIP=1 IF=0"
    sr = await h.wait_if("T3 address")
    assert sr & (RXACK | BUSY | AL | TIP | IF) == BUSY | IF, f"T3: SR=0x{sr:02X} after START + address, expected 0x41"
    assert i2c.scl == 0, "T3: SCL not held low between commands"
    await i2c.wait(300)                                     # the bus stays claimed between commands
    assert i2c.scl == 0, "T3: SCL not held low while waiting for the next command"
    await h.expect(SR, BUSY | IF, "T3 SR while waiting", mask=RXACK | BUSY | AL | TIP | IF)
    await bus.write(CR, IACK, "T3")
    await h.expect(SR, BUSY, "T3 SR after IACK", mask=RXACK | BUSY | AL | TIP | IF)
    for i, b in enumerate((0x00, 0xFF, 0xA5)):
        sr = await h.cmd(WR | (STO if i == 2 else 0), f"T3 data byte {i}", data=b)
        assert not sr & RXACK, f"T3: RxACK=1 after data byte {i}"
    await h.check_log(["S", ("A", DEV << 1, 0), ("W", 0x00, 0), ("W", 0xFF, 0), ("W", 0xA5, 0), "P"], "T3 write transfer")

    # T4
    await h.check_log(await h.read_xfer([0x3C, 0x00, 0xFF], "T4"), "T4 read transfer")

    # T5
    want = await h.write_xfer(DEV, [0x10], "T5 write part", stop=False)
    want += await h.read_xfer([0x81, 0x7E], "T5 read part")
    await h.check_log(want, "T5 repeated START")

    # T6
    want = await h.write_xfer(0x2A, [], "T6 absent device", stop=False)
    await h.check_log(want, "T6 address not acknowledged", busy=1)
    sr = await h.cmd(STO, "T6 STOP only")
    await h.check_log(["P"], "T6 STOP only")
    i2c.rx_nack_at = 1
    want = await h.write_xfer(DEV, [0x11, 0x22], "T6 data NACK")
    await h.check_log(want, "T6 data byte not acknowledged")
    i2c.rx_nack_at = None
    want = await h.write_xfer(0x2A, [], "T6 absent device with STOP")
    await h.check_log(want, "T6 address + STOP in one command")

    # T7
    await bus.write(CR, IACK, "T7")
    await bus.write(CTR, 0xC0, "T7")
    await i2c.wait(3)
    assert val(dut.inta_o, "T7") == 0, "T7: inta_o is 1 with IF=0"
    await bus.write(TXR, DEV << 1, "T7")
    await bus.write(CR, STA | WR | STO, "T7")
    await h.wait_if("T7")
    await i2c.wait(3)
    assert val(dut.inta_o, "T7") == 1, "T7: inta_o is 0 with IF=1 and IEN=1"
    await bus.write(CTR, 0x80, "T7")
    await i2c.wait(3)
    assert val(dut.inta_o, "T7") == 0, "T7: inta_o is 1 with IEN=0"
    await bus.write(CTR, 0xC0, "T7")
    await i2c.wait(3)
    assert val(dut.inta_o, "T7") == 1, "T7: inta_o is 0 after IEN was set with IF=1"
    await bus.write(CR, IACK, "T7")
    await i2c.wait(3)
    assert val(dut.inta_o, "T7") == 0, "T7: inta_o is 1 after IACK"
    await h.check_log(["S", ("A", DEV << 1, 0), "P"], "T7")
    await bus.write(CTR, 0x80, "T7")

    # T8
    i2c.rate_check = False
    i2c.stretch = 1.0
    want = await h.write_xfer(DEV, [0xC3, 0x5A], "T8 write")
    await h.check_log(want, "T8 write with clock stretching")
    await h.check_log(await h.read_xfer([0x96, 0x0F], "T8 read"), "T8 read with clock stretching")
    i2c.stretch = 0.0

    # T9
    i2c.rate_check = True
    for prer in (3, 4, 15):
        await h.enable(prer, f"T9 PRER={prer}")
        want = await h.write_xfer(DEV, [0x55 ^ prer], f"T9 PRER={prer} write")
        await h.check_log(want, f"T9 PRER={prer} write")
        await h.check_log(await h.read_xfer([0xE0 | prer], f"T9 PRER={prer} read"), f"T9 PRER={prer} read")
    await h.enable(0x0103, "T9 PRER=0x0103")
    want = await h.write_xfer(0x2A, [], "T9 PRER=0x0103")
    await h.check_log(want, "T9 PRER=0x0103")

    # T10
    i2c.rate_check = False
    await h.enable(7, "T10")
    await h.cmd(STA | WR, "T10 address", data=DEV << 1)
    i2c.kill_bit = 3                                         # another master sends 0 where the core sends 1
    await bus.write(TXR, 0xFF, "T10")
    await bus.write(CR, WR | IACK, "T10")
    sr = await h.wait_if("T10 arbitration")
    assert sr & AL, f"T10: AL not set after SDA was low while the core sent 1 (SR=0x{sr:02X})"
    assert not sr & TIP, f"T10: TIP still 1 after arbitration was lost (SR=0x{sr:02X})"
    await i2c.wait(4)
    assert val(dut.scl_o, "T10") == 1 and val(dut.sda_o, "T10") == 1, "T10: lines not released after arbitration was lost"
    await i2c.wait(20 * i2c.P)
    assert val(dut.scl_o, "T10") == 1 and val(dut.sda_o, "T10") == 1, "T10: core drives the bus after losing arbitration"
    i2c.x_sda = 1                                            # the other master ends with a STOP
    await i2c.wait(8)
    await h.expect(SR, AL | IF, "T10 SR after the foreign STOP", mask=BUSY | AL | TIP | IF)
    i2c.foreign = False
    i2c.take_log()
    i2c.ok("T10")
    want = await h.write_xfer(DEV, [0x77], "T10 recovery")   # a command with STA clears AL (checked in cmd)
    await h.check_log(want, "T10 transfer after arbitration loss")

    # T11
    i2c.tx = [0x00, 0x00]
    await h.cmd(STA | WR, "T11 address", data=(DEV << 1) | 1)
    i2c.stop_bit = 4
    await bus.write(CR, RD | IACK, "T11")
    sr = await h.wait_if("T11 arbitration")
    assert sr & AL, f"T11: AL not set after a STOP from another device during a read (SR=0x{sr:02X})"
    assert not sr & (TIP | BUSY), f"T11: SR=0x{sr:02X} after the foreign STOP, expected TIP=0 BUSY=0"
    await i2c.wait(20 * i2c.P)
    assert val(dut.scl_o, "T11") == 1 and val(dut.sda_o, "T11") == 1, "T11: core drives the bus after losing arbitration"
    i2c.foreign = False
    i2c.take_log()
    i2c.ok("T11")
    await h.check_log(await h.read_xfer([0x42, 0x24], "T11 recovery"), "T11 transfer after arbitration loss")

    # T12
    for i in range(8):
        await h.enable(random.choice([3, 4, 6, 9]), f"T12[{i}]")
        i2c.stretch = random.choice([0.0, 0.0, 0.3])
        i2c.rate_check = i2c.stretch == 0.0
        tag = f"T12[{i}]"
        kind = random.choice("wrc")
        if kind == "w":
            want = await h.write_xfer(DEV, [random.getrandbits(8) for _ in range(random.randint(1, 3))], tag)
        elif kind == "r":
            want = await h.read_xfer([random.getrandbits(8) for _ in range(random.randint(1, 3))], tag)
        else:
            want = await h.write_xfer(DEV, [random.getrandbits(8)], tag, stop=False)
            want += await h.read_xfer([random.getrandbits(8) for _ in range(random.randint(1, 2))], tag)
        await h.check_log(want, tag)
    i2c.stretch, i2c.rate_check = 0.0, False

    # T13
    await h.enable(7, "T13")
    await h.cmd(STA | WR, "T13 address", data=DEV << 1)
    await bus.write(TXR, 0x0F, "T13")
    await bus.write(CR, WR | IACK, "T13")
    await i2c.wait(100)
    await do_reset(dut, i2c)
    assert val(dut.scl_o, "T13") == 1 and val(dut.sda_o, "T13") == 1, "T13: bus lines not released after reset"
    assert val(dut.inta_o, "T13") == 0, "T13: inta_o is 1 after reset"
    await h.expect(PRER_LO, 0xFF, "T13 PRER low after reset")
    await h.expect(CTR, 0x00, "T13 CTR after reset")
    await h.expect(SR, 0x00, "T13 SR after reset")
    await h.enable(4, "T13")
    i2c.rate_check = True
    want = await h.write_xfer(DEV, [0x3D], "T13 write after reset", stop=False)
    want += await h.read_xfer([0xB8], "T13 read after reset")
    await h.check_log(want, "T13 transfer after reset")
