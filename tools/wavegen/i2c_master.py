#!/usr/bin/env python3
"""Generates problems/i2c_master/spec_wave.md (WaveDrom strings built column by column)."""
import json, sys, itertools
from pathlib import Path

uid = itertools.count()


def lab(text, color="="):
    return (text, next(uid), color)


class D:
    """One phase-column diagram. Rows: host, scl_o, sda_o, other (other device on SDA), slave_scl, SCL, SDA, bit + status."""

    def __init__(self, status, show_slave_scl=False, other_name="slave SDA"):
        self.cols = []
        self.s = dict(scl_o="1", sda_o="1", slave="1", sscl="1")
        self.st = dict(status)
        self.host = lab("idle", "x")
        self.bit = lab("", "x")
        self.show_sscl = show_slave_scl
        self.other_name = other_name

    def col(self, host=None, bit=None, **kw):
        for k, v in kw.items():
            (self.s if k in self.s else self.st)[k] = v
        if host is not None:
            self.host = lab(host, "5") if host else lab("", "x")
        if bit is not None:
            self.bit = bit
        c = dict(self.s)
        c.update(self.st)
        c["host"], c["bit"] = self.host, self.bit
        c["SCL"] = "1" if c["scl_o"] == "1" and c["sscl"] == "1" else "0"
        c["SDA"] = "1" if c["sda_o"] == "1" and c["slave"] == "1" else "0"
        self.cols.append(c)
        if host:                       # a host write is one column wide
            self.host = lab("", "x")

    # ---- sequences (one column = one phase of at least P clk cycles) ----
    def start(self, repeated=False):
        b = lab("repeated START" if repeated else "START", "4")
        self.col(bit=b, sda_o="1")
        self.col(scl_o="1")
        self.col(sda_o="0", BUSY="1") if "BUSY" in self.st else self.col(sda_o="0")
        self.col()
        self.col(scl_o="0")
        self.col()

    def wbit(self, v, name, slave_after=None, done=None):
        """Core drives one bit. slave_after: level the slave puts on SDA after SCL falls. done: status changes at the end."""
        self.col(bit=lab(name, "3"), sda_o=str(v))
        self.col(scl_o="1")
        self.col()
        kw = dict(scl_o="0")
        if slave_after is not None:
            kw["slave"] = str(slave_after)
        if done:
            kw.update(done)
        self.col(**kw)
        self.col()

    def rbit(self, name, slave_after=None, done=None, color="4"):
        """Core releases SDA and samples it while SCL is high."""
        self.col(bit=lab(name, color), sda_o="1")
        self.col(scl_o="1")
        self.col()
        kw = dict(scl_o="0")
        if slave_after is not None:
            kw["slave"] = str(slave_after)
        if done:
            kw.update(done)
        self.col(**kw)
        self.col()

    def write_byte(self, value, slave_ack, done):
        bits = [(value >> i) & 1 for i in range(7, -1, -1)]
        for i, b in enumerate(bits):
            self.wbit(b, f"bit {7 - i} = {b}", slave_after=(0 if slave_ack else 1) if i == 7 else None)
        self.rbit("ACK from slave" if slave_ack else "no ACK", slave_after=1, done=done, color="6")

    def read_byte(self, value, nack, done):
        bits = [(value >> i) & 1 for i in range(7, -1, -1)]
        for i, b in enumerate(bits):
            nxt = bits[i + 1] if i < 7 else 1
            self.rbit(f"bit {7 - i} = {b}", slave_after=nxt)
        self.wbit(1 if nack else 0, "core: no ACK" if nack else "core: ACK", done=done)
        self.cols  # noqa

    def stop(self, done=None):
        self.col(bit=lab("STOP", "4"), sda_o="0")
        self.col(scl_o="1")
        self.col()
        kw = dict(sda_o="1")
        if "BUSY" in self.st:
            kw["BUSY"] = "0"
        if done:
            kw.update(done)
        self.col(**kw)
        self.col(bit=lab("", "x"))

    def idle(self, n=1, **kw):
        self.col(bit=lab("", "x"), **kw)
        for _ in range(n - 1):
            self.col()

    # ---- output ----
    def render(self, head=None):
        rows = [("host write", "host"), ("scl_o", "scl_o"), ("sda_o", "sda_o"), (self.other_name, "slave")]
        if self.show_sscl:
            rows.append(("slave SCL", "sscl"))
        rows += [("scl_i (clock line)", "SCL"), ("sda_i (data line)", "SDA"), ("", "bit"), None]
        rows += [(k, k) for k in self.st]
        sig = []
        for r in rows:
            if r is None:
                sig.append({})
                continue
            name, key = r
            wave, data, prev = "", [], None
            for c in self.cols:
                v = c[key]
                if v == prev:
                    wave += "."
                elif isinstance(v, tuple):
                    if v[2] == "x":
                        wave += "x"
                    else:
                        wave += v[2]
                        data.append(v[0])
                else:
                    wave += v
                prev = v
            row = {"name": name, "wave": wave}
            if data:
                row["data"] = data
            sig.append(row)
        return block(sig, head)


def block(sig, head=None):
    lines = ['{ "signal": [']
    body = []
    for s in sig:
        body.append("  " + json.dumps(s, ensure_ascii=False))
    lines.append(",\n".join(body))
    if head:
        lines.append('],\n  "head": { "text": ' + json.dumps(head, ensure_ascii=False) + " }\n}")
    else:
        lines.append("]}")
    return "```wavedrom\n" + "\n".join(lines) + "\n```"


def reg(fields):
    return "```wavedrom\n" + json.dumps({"reg": fields, "config": {"bits": 8}}, ensure_ascii=False) + "\n```"


out = []
A = out.append

A("Design the module whose behavior is shown by the following diagrams (WaveDrom notation). `scl_o` and `sda_o` are this "
  "device's contribution to the open-drain I2C clock and data lines (0 = pull the line low, 1 = release it); `scl_i` and "
  "`sda_i` are the resulting line levels, which other devices can also pull low at any time. In Diagrams 1, 14 and 16 each "
  "column is one `clk` cycle: inputs are sampled at the rising edge that ends the column and outputs change just after it. "
  "In all other waveforms `clk` is not drawn and each column is one phase lasting at least P = PRER + 1 `clk` cycles; "
  "rows that are not ports (`host write`, `slave SDA`, the status bits of SR) show what the host writes, what another "
  "device drives, and what the host would read.")

# ---------------- Diagram 1: register bus ----------------
A("\n**Diagram 1 — register bus: a write to address 3 (TXR), then a read of address 4 (SR). Addresses: 0 = PRER low byte, "
  "1 = PRER high byte (16-bit prescale register, read/write, reset 0xFFFF), 2 = CTR (read/write, reset 0x00), 3 = write TXR "
  "(transmit register) / read RXR (receive register), 4 = write CR (command register) / read SR (status register, reads "
  "0x00 after reset), 5 to 7 = not used**\n")
A(block([
    {"name": "clk",   "wave": "p........."},
    {"name": "cyc_i", "wave": "01.0.1.0.."},
    {"name": "stb_i", "wave": "01.0.1.0.."},
    {"name": "we_i",  "wave": "x1.x.0.x.."},
    {"name": "adr_i", "wave": "x=.x.=.x..", "data": ["3", "4"]},
    {"name": "dat_i", "wave": "x=.x......", "data": ["0xA2"]},
    {},
    {"name": "ack_o", "wave": "0.10..10.."},
    {"name": "dat_o", "wave": "x.....=x..", "data": ["SR"]},
], "An access is in progress while cyc_i = stb_i = 1. The host holds its signals until the rising edge at which it sees ack_o = 1, "
   "then drives cyc_i = stb_i = 0 for at least one cycle. ack_o rises on the first rising edge at which the access is seen, is 1 for "
   "exactly one cycle per access and 0 otherwise; dat_o holds the read value while ack_o = 1; every access takes effect exactly once."))

# ---------------- Diagrams 2-4: bit fields ----------------
A("\n**Diagram 2 — CTR (address 2, read/write, reset 0x00): EN = 1 enables the core, IEN = 1 enables the interrupt output; the host "
  "writes the other bits as 0. The host changes PRER only while EN = 0, PRER is at least 3, and the host clears EN only while no "
  "command is in progress**\n")
A(reg([{"name": "0", "bits": 6, "type": 1}, {"name": "IEN", "bits": 1}, {"name": "EN", "bits": 1}]))
A("\n**Diagram 3 — CR (write to address 4). A write with RD, WR or STO set starts a command; while EN = 0 such a write is ignored. "
  "ACK is the acknowledge bit the core sends after a read byte (0 = pull the data line low, 1 = leave it released). IACK = 1 clears "
  "IF; it can be written on its own or together with a new command and is not a command by itself. The host never sets RD and WR "
  "together, never sets STA without RD or WR, and never writes a new command while one is in progress**\n")
A(reg([{"name": "IACK", "bits": 1}, {"name": "0", "bits": 2, "type": 1}, {"name": "ACK", "bits": 1}, {"name": "WR", "bits": 1},
       {"name": "RD", "bits": 1}, {"name": "STO", "bits": 1}, {"name": "STA", "bits": 1}]))
A("\n**Diagram 4 — SR (read of address 4, 0x00 after reset); bits 4 to 2 read as 0**\n")
A(reg([{"name": "IF", "bits": 1}, {"name": "TIP", "bits": 1}, {"name": "0", "bits": 3, "type": 1}, {"name": "AL", "bits": 1},
       {"name": "BUSY", "bits": 1}, {"name": "RxACK", "bits": 1}]))

ST = lambda **kw: dict(kw)  # noqa

# ---------------- Diagram 5: START + write ----------------
d = D(ST(TIP="0", IF="0", RxACK="0", BUSY="0"))
d.idle(1)
d.col(host="CR ← 0x90 (STA, WR); TXR = 0xA2", TIP="1")
d.start()
d.write_byte(0xA2, True, dict(TIP="0", IF="1", RxACK="0"))
d.idle(4)
A("\n**Diagram 5 — command STA + WR with TXR = 0xA2, acknowledged by the slave. Order within a command: START (if STA), then the "
  "byte, then the ninth clock pulse, then STOP (if STO). A written byte goes out most significant bit first, one bit per clock "
  "pulse; the core then releases the data line for a ninth pulse and stores the level of the data line during that pulse in "
  "RxACK (0 = acknowledged). With no STO the core keeps the clock line low and waits, for any length of time, for the next "
  "command**\n")
A(d.render("Timing, P = PRER + 1 clk cycles: every low phase and every high phase of the clock line lasts at least P cycles; within "
           "one command, with no clock stretching, one clock-line rising edge to the next is at least 4P and at most 6P + 4 cycles. "
           "Except for START and STOP, sda_o changes only while the clock line is low and at least P cycles before scl_o is released "
           "for the next high phase. START: both lines high at least P cycles before the data line falls, and the clock line stays "
           "high at least P cycles after it. TIP is 1 from the write of a command with RD or WR until that command has completed; IF "
           "is set when a command completes; TIP, RxACK, AL and BUSY may settle up to 2 clk cycles after IF. BUSY is 1 from a START "
           "on the bus to the next STOP on the bus, whichever device generated them, and may follow the bus by up to 8 clk cycles."))

# ---------------- Diagram 6: write + STOP, not acknowledged ----------------
d = D(ST(TIP="0", IF="0", RxACK="0", BUSY="1"))
d.s.update(scl_o="0", sda_o="1")
d.idle(1)
d.col(host="CR ← 0x51 (STO, WR, IACK); TXR = 0x0F", TIP="1")
d.write_byte(0x0F, False, dict(RxACK="1"))
d.stop(dict(TIP="0", IF="1"))
d.idle(2)
A("\n**Diagram 6 — command WR + STO with TXR = 0x0F while the core holds the bus; the slave does not acknowledge, so RxACK = 1. "
  "After the STOP both lines stay released. TIP covers the whole command including its STOP**\n")
A(d.render("STOP: the data line is low at least P cycles before the clock line rises, and the clock line has been high at least P "
           "cycles before the data line rises."))

# ---------------- Diagram 7: read with ACK ----------------
d = D(ST(TIP="0", IF="0", BUSY="1"))
d.s.update(scl_o="0", sda_o="1")
d.st["RXR"] = lab("previous")
d.idle(1)
d.col(host="CR ← 0x21 (RD, IACK), ACK = 0", TIP="1", slave="1")
d.s["slave"] = "1"
d.read_byte(0xC5, False, dict(TIP="0", IF="1", RXR=lab("0xC5")))
d.idle(3)
A("\n**Diagram 7 — command RD with ACK = 0: the slave sends 0xC5. The core releases the data line, receives 8 bits, most significant "
  "bit first, into RXR, then pulls the data line low in the ninth clock pulse (acknowledge). RXR holds the received byte once the "
  "command has completed**\n")
A(d.render("A slave puts each data bit and its acknowledge bit on the data line within 1 clk cycle after the clock line falls and "
           "holds it until the clock line falls again; the core samples sda_i while the clock line is high. scl_i and sda_i change "
           "synchronously with clk and carry no glitches."))

# ---------------- Diagram 8: read with NACK + STOP ----------------
d = D(ST(TIP="0", IF="0", BUSY="1"))
d.s.update(scl_o="0", sda_o="1", slave="0")
d.st["RXR"] = lab("previous")
d.idle(1)
d.col(host="CR ← 0x69 (STO, RD, ACK = 1, IACK)", TIP="1")
d.read_byte(0x3A, True, None)
d.stop(dict(TIP="0", IF="1", RXR=lab("0x3A")))
d.idle(2)
A("\n**Diagram 8 — command RD + STO with ACK = 1: the slave sends 0x3A; the core leaves the data line released in the ninth clock "
  "pulse (not acknowledge), then generates the STOP**\n")
A(d.render())

# ---------------- Diagram 9: repeated START ----------------
d = D(ST(TIP="0", IF="0", RxACK="0", BUSY="1"))
d.s.update(scl_o="0", sda_o="1")
d.idle(1)
d.col(host="CR ← 0x91 (STA, WR, IACK); TXR = 0xA3", TIP="1")
d.start(repeated=True)
d.write_byte(0xA3, True, dict(TIP="0", IF="1", RxACK="0"))
d.idle(2)
A("\n**Diagram 9 — repeated START: command STA + WR written while the core already holds the bus (clock line low). The core first "
  "releases the data line, then the clock line, then generates the START and sends TXR = 0xA3**\n")
A(d.render())

# ---------------- Diagram 10: STOP only ----------------
d = D(ST(IF="0", BUSY="1"))
d.s.update(scl_o="0", sda_o="1")
d.idle(1)
d.col(host="CR ← 0x41 (STO, IACK)")
d.stop(dict(IF="1"))
d.idle(2)
A("\n**Diagram 10 — command STO alone: only the STOP condition is generated; IF is set when it has completed**\n")
A(d.render())

# ---------------- Diagram 11: clock stretching ----------------
d = D(ST(TIP="1"), show_slave_scl=True)
d.s.update(scl_o="0", sda_o="1")
d.col(bit=lab("bit 7 = 1", "3"), sda_o="1")
d.col(scl_o="1")
d.col()
d.col(scl_o="0", sscl="0")
d.col()
d.col(bit=lab("bit 6 = 0", "3"), sda_o="0")
d.col(scl_o="1")
d.col()
d.col()
d.col(sscl="1")
d.col()
d.col(scl_o="0")
d.col()
d.col(bit=lab("bit 5 = 1", "3"), sda_o="1")
d.col(scl_o="1")
d.col()
d.col(scl_o="0")
d.col()
A("\n**Diagram 11 — clock stretching during a written byte that begins 1, 0, 1: a slave holds the clock line low after the core has released "
  "`scl_o`. The core waits until `scl_i` is high and only then counts the high phase, which must still last at least P cycles on "
  "the bus. A slave may do this on any clock pulse, for any length of time**\n")
A(d.render("bit 6: scl_o is released but the clock line stays low while the slave holds it; the high phase is counted from the actual "
           "rising edge of scl_i."))

# ---------------- Diagram 12: arbitration lost, data bit ----------------
d = D(ST(TIP="0", IF="0", AL="0", BUSY="1"), other_name="other device SDA")
d.s.update(scl_o="0", sda_o="1")
d.idle(1)
d.col(host="CR ← 0x11 (WR, IACK); TXR = 0xFF", TIP="1")
d.col(bit=lab("bit 7 = 1", "3"), sda_o="1")
d.col(scl_o="1")
d.col()
d.col(scl_o="0", slave="0")
d.col()
d.col(bit=lab("bit 6 = 1: sda_i is 0", "9"), sda_o="1")
d.col(scl_o="1")
d.col(bit=lab("arbitration lost: lines released", "9"), TIP="0", IF="1", AL="1")
d.col()
d.col()
d.col(bit=lab("STOP by the other device", "4"), slave="1", BUSY="0")
d.col(bit=lab("", "x"))
d.col(host="CR ← 0x91 (STA, WR, IACK)", TIP="1", IF="0", AL="0")
d.start()
d.col(bit=lab("bit 7 …", "3"))
A("\n**Diagram 12 — arbitration lost, first case: the core has released `sda_o` to send a 1 (a data bit of a written byte, or its own "
  "not-acknowledge after a read) and `sda_i` is 0 while the clock line is high. The core releases both lines within 4 clk cycles "
  "and does not drive them again until a new command is written, abandons the command (TIP = 0), and sets AL and IF. AL stays 1 "
  "until a command with STA is written, which clears it**\n")
A(d.render("IF is set when a command completes and also when arbitration is lost."))

# ---------------- Diagram 13: arbitration lost, foreign STOP ----------------
d = D(ST(TIP="0", IF="0", AL="0", BUSY="1"), other_name="other device SDA")
d.s.update(scl_o="0", sda_o="1", slave="1")
d.idle(1)
d.col(host="CR ← 0x21 (RD, IACK)", TIP="1")
d.col(bit=lab("bit 7 = 1", "4"), sda_o="1")
d.col(scl_o="1")
d.col()
d.col(scl_o="0", slave="0")
d.col()
d.col(bit=lab("bit 6 = 0", "4"))
d.col(scl_o="1")
d.col(bit=lab("STOP on the bus", "9"), slave="1", BUSY="0")
d.col(bit=lab("arbitration lost: lines released", "9"), TIP="0", IF="1", AL="1")
d.col()
d.col()
d.col(bit=lab("", "x"))
A("\n**Diagram 13 — arbitration lost, second case: a STOP condition (data line rising while the clock line is high) appears on the bus "
  "during a command and the core is not generating a STOP itself. Same reaction as in Diagram 12: both lines released within 4 clk "
  "cycles and not driven again until a new command is written, TIP = 0, AL = 1, IF = 1**\n")
A(d.render())

# ---------------- Diagram 14: IF, IACK, inta_o ----------------
A("\n**Diagram 14 — interrupt (each column is one `clk` cycle; register writes are drawn in the cycle of their `ack_o`): `inta_o` is 1 "
  "when IF and IEN are both 1 and 0 otherwise; it may follow IF and IEN with a delay of up to 2 clk cycles. A write to CR with "
  "IACK = 1 clears IF**\n")
A(block([
    {"name": "clk",        "wave": "p..............."},
    {"name": "host write", "wave": "x...5x...5x.....", "data": ["CTR ← 0xC0 (EN, IEN)", "CR ← 0x01 (IACK)"]},
    {"name": "event",      "wave": "x6x.............", "data": ["command completes"]},
    {},
    {"name": "IF",         "wave": "0.1.......0....."},
    {"name": "IEN",        "wave": "0....1.........."},
    {"name": "inta_o",     "wave": "0.....1....0...."},
], "IF set with IEN = 0: inta_o stays 0. Setting IEN while IF = 1 raises inta_o. IACK clears IF, and inta_o falls."))

# ---------------- Diagram 15: disabled ----------------
d = D(ST(TIP="0", IF="0", BUSY="0"))
d.idle(1)
d.col(host="CTR = 0x00 (EN = 0): CR ← 0x90 (STA, WR)")
d.idle(6)
A("\n**Diagram 15 — a command written while EN = 0 is ignored: both lines stay released and SR stays 0x00**\n")
A(d.render())

# ---------------- Diagram 16: reset ----------------
A("\n**Diagram 16 — reset during a transfer (each column is one `clk` cycle): `rst` is sampled on the rising edge of `clk`; all "
  "registers and status bits take their reset values (PRER = 0xFFFF, CTR = 0x00, SR = 0x00, `inta_o` = 0, `ack_o` = 0) and both "
  "lines are released. After reset, and while no transfer has been started, both lines are released**\n")
A(block([
    {"name": "clk",    "wave": "p......."},
    {"name": "rst",    "wave": "0.1.0..."},
    {},
    {"name": "scl_o",  "wave": "0..1...."},
    {"name": "sda_o",  "wave": "0..1...."},
    {"name": "PRER",   "wave": "=..=....", "data": ["0x0007", "0xFFFF"]},
    {"name": "CTR",    "wave": "=..=....", "data": ["0xC0", "0x00"]},
    {"name": "SR",     "wave": "=..=....", "data": ["0x43", "0x00"]},
    {"name": "inta_o", "wave": "1..0...."},
]))

Path(sys.argv[1]).write_text("\n".join(out) + "\n")
