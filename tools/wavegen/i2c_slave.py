import json, sys
out = []
def W(s=""): out.append(s)

def comp(vals):
    s, prev = "", None
    for v in vals:
        c = str(v)
        s += "." if c == prev else c
        prev = c
    return s

def labrow(name, segs):
    """segs: list of (label or None, ncols, colorchar)"""
    wave, data = "", []
    prevnone = False
    for lab, n, ch in segs:
        if lab is None:
            wave += ("." if prevnone else "x") + "." * (n - 1); prevnone = True
        else:
            wave += ch + "." * (n - 1); data.append(lab); prevnone = False
    return {"name": name, "wave": wave, "data": data}

def emit(title, rows, head=None):
    n = {len(r["wave"]) for r in rows if r}
    assert len(n) == 1, (title, [(r["name"], len(r["wave"])) for r in rows if r])
    W(f"**{title}**"); W(); W("```wavedrom"); W('{ "signal": [')
    W(",\n".join("  " + json.dumps(r, ensure_ascii=False) for r in rows))
    W("]" + (',\n  "head": { "text": ' + json.dumps(head, ensure_ascii=False) + " }" if head else "")); W("}"); W("```"); W()

class Bits:
    """bit-level builder: 2 columns per scl pulse (low, high)."""
    def __init__(s): s.scl=[]; s.m=[]; s.o=[]; s.lab=[]
    def col(s, scl, m, o, lab=None): s.scl.append(scl); s.m.append(m); s.o.append(o); s.lab.append(lab)
    def bit(s, m, o, lab, ch="4"): s.col(0, m, o, (lab, ch)); s.col(1, m, o, "cont")
    def start(s): s.col(1, 1, 1, None); s.col(1, 0, 1, ("S", "3"))
    def rstart(s): s.col(0, 1, 1, ("Sr", "3")); s.col(1, 1, 1, "cont"); s.col(1, 0, 1, "cont")
    def stop(s): s.col(0, 0, 1, ("P", "3")); s.col(1, 0, 1, "cont"); s.col(1, 1, 1, "cont")
    def mbyte(s, v, names=None, ch="4", nbits=8):
        for i in range(nbits):
            b = (v >> (7 - i)) & 1
            s.bit(b, 1, names[i] if names else str(7 - i), ch)
    def dbyte(s, v, first=0, last=7):
        for i in range(first, last + 1):
            b = (v >> (7 - i)) & 1
            s.bit(1, b, str(7 - i), "6")
    def rows(s, extra=()):
        segs = []
        for l in s.lab:
            if l == "cont": segs[-1][1] += 1
            elif l is None:
                if segs and segs[-1][0] is None: segs[-1][1] += 1
                else: segs.append([None, 1, "x"])
            else: segs.append([l[0], 1, l[1]])
        line = [a & b for a, b in zip(s.m, s.o)]
        return [{"name": "scl", "wave": comp(s.scl)}, {"name": "sda_i", "wave": comp(line)},
                {"name": "sda_o", "wave": comp(s.o)}, labrow("bit", [tuple(x) for x in segs])] + list(extra)
    def n(s): return len(s.scl)

ADDR = ["a6","a5","a4","a3","a2","a1","a0"]

W("Design the module whose behavior is shown by the following timing diagrams (WaveDrom notation). `clk` is the system clock and is much faster than the I2C bus; `rst` is an active-high synchronous reset. `scl` is the I2C clock line, driven only by the master. The I2C data line is open-drain: `sda_i` is the level of the line as seen on the bus (low if the master or this device pulls it low), and `sda_o` is this device's contribution (0 = pull the line low, 1 = release it). `scl` and `sda_i` are not synchronous to `clk`. In Diagrams 1–5 each column is half an `scl` period and `clk` is not drawn; in Diagrams 6–11 each column is one whole byte with its acknowledge bit, or one START (S), repeated START (Sr) or STOP (P) condition.")
W()

# D1
b = Bits(); b.start(); b.mbyte(0x78, ADDR + ["W"]); b.bit(1, 0, "ACK", "5"); b.mbyte(0x00, nbits=2, ch="7")
emit("Diagram 1 — START, address byte 0x78 (device address 0x3C, direction bit 0 = write), acknowledged by this device",
     b.rows(),
     "START = sda_i falls while scl is high; apart from START and STOP the data line changes only while scl is low. Bytes are sent MSB first, one bit per scl pulse, valid while scl is high. The first byte after a START holds a 7-bit device address (bits 7..1) and the direction (bit 0). This device's address is 0x3C: it pulls sda_o low for the 9th pulse (ACK) and releases it in the low phase after that pulse.")

# D2
b = Bits(); b.mbyte(0x89, ch="7"); b.bit(1, 0, "ACK", "5"); b.stop()
n = b.n()
reg = labrow("reg0_o", [("old", 16, "="), ("0x89", n - 16, "=")])
emit("Diagram 2 — write transfer: a data byte (0x89, written to register 0) is acknowledged; the register output changes; STOP",
     b.rows([{}, reg]),
     "STOP = sda_i rises while scl is high. reg0_o must have the new value no later than the falling edge of scl that ends the acknowledge bit. Every byte of a write transfer is acknowledged like this.")

# D3
b = Bits(); b.start(); b.mbyte(0x79, ADDR + ["R"]); b.bit(1, 0, "ACK", "5"); b.dbyte(0xAB); b.bit(0, 1, "master ACK", "5"); b.dbyte(0xCD, 0, 1)
emit("Diagram 3 — read transfer: address byte 0x79 (direction bit 1 = read), then this device sends 0xAB; the master acknowledges, so the next byte (0xCD) follows",
     b.rows(),
     "This device drives each data bit on sda_o (0 = pull low, 1 = release) and releases sda_o for the 9th pulse, in which the master acknowledges by pulling the line low.")

# D4
b = Bits(); b.dbyte(0xCD, 5, 7); b.bit(1, 1, "no ACK", "5"); b.stop()
emit("Diagram 4 — read transfer: the master does not acknowledge the byte (sda_i high during the 9th pulse); this device releases the line and sends nothing more until the next START",
     b.rows())

# D5 START in the middle of a byte
b = Bits(); b.start(); b.mbyte(0x78, ADDR + ["W"], nbits=3); b.rstart(); b.mbyte(0x78, ADDR + ["W"], nbits=3)
emit("Diagram 5 — a START at any time, also in the middle of a byte or transfer, begins a new transfer: the partial byte is discarded and the next 8 bits are a new address byte",
     b.rows())

# byte-level
def bytelevel(title, cols, rows, head=None):
    """cols: list of (bus label, color, ack label)"""
    bus = labrow("bus", [(c[0], 1, c[1]) for c in cols])
    ack = labrow("9th bit", [(c[2], 1, "5") for c in cols])
    extra = []
    for name, vals in rows:
        segs = []
        for v in vals:
            if segs and segs[-1][0] == v: segs[-1][1] += 1
            else: segs.append([v, 1, "="])
        extra.append(labrow(name, [tuple(x) for x in segs]))
    emit(title, [bus, ack, {}] + extra, head)

S=("S","3",None); P=("P","3",None); Sr=("Sr","3",None)
def M(v, ack="ACK by device"): return (v, "4", ack)       # sent by master
def D(v, ack): return (v, "6", ack)                        # sent by this device
MA, MN, NO = "ACK by master", "no ACK", "no ACK"

bytelevel("Diagram 6 — write transfer: the first byte after the address byte is stored in the 8-bit register pointer; each further byte is written to the register selected by the pointer, then the pointer is increased by 1",
  [S, M("0x78"), M("0x00"), M("0x89"), M("0xAB"), M("0xCD"), M("0xEF"), P],
  [("pointer", [None, None, "0x00", "0x01", "0x02", "0x03", "0x04", "0x04"]),
   ("reg0_o", [None, None, None, "0x89", "0x89", "0x89", "0x89", "0x89"]),
   ("reg1_o", [None, None, None, None, "0xAB", "0xAB", "0xAB", "0xAB"]),
   ("reg2_o", [None, None, None, None, None, "0xCD", "0xCD", "0xCD"]),
   ("reg3_o", [None, None, None, None, None, None, "0xEF", "0xEF"])],
  "Each row shows the value after the byte in that column. Registers 0 to 3 are read/write and drive reg0_o to reg3_o. The pointer and registers 0 to 3 are unspecified (x) after reset until they are written over the bus.")

bytelevel("Diagram 7 — set the pointer, STOP, then a read transfer: each byte sent is the register selected by the pointer, and the pointer is increased by 1 after every byte, including the last one",
  [S, M("0x78"), M("0x00"), P, S, M("0x79"), D("0x89", MA), D("0xAB", MA), D("0xCD", MA), D("0xEF", MN), P],
  [("pointer", ["0x04", "0x04", "0x00", "0x00", "0x00", "0x00", "0x01", "0x02", "0x03", "0x04", "0x04"])],
  "Continues from Diagram 6. The bytes 0x89, 0xAB, 0xCD, 0xEF are sent by this device. The pointer is changed only by the pointer byte of a write transfer and by the increment after each byte written or read; STOP, START and the address byte leave it unchanged.")

bytelevel("Diagram 8 — registers 4 to 7 are read-only and return the current values of reg4_i to reg7_i; a write to them is acknowledged and advances the pointer but has no other effect",
  [S, M("0x78"), M("0x04"), M("0xFF"), M("0xFF"), P, S, M("0x78"), M("0x04"), P, S, M("0x79"), D("0x12", MA), D("0x34", MA), D("0x56", MA), D("0x78", MN), P],
  [("pointer", ["0x04", "0x04", "0x04", "0x05", "0x06", "0x06", "0x06", "0x06", "0x04", "0x04", "0x04", "0x04", "0x05", "0x06", "0x07", "0x08", "0x08"]),
   ("reg4_i", ["0x12"] * 17), ("reg5_i", ["0x34"] * 17), ("reg6_i", ["0x56"] * 17), ("reg7_i", ["0x78"] * 17)],
  "reg0_o to reg3_o are unchanged by this sequence.")

bytelevel("Diagram 9 — repeated START (no STOP between the two parts), and the pointer keeps its value across STOP conditions, repeated STARTs and transfers in either direction",
  [S, M("0x78"), M("0x01"), Sr, M("0x79"), D("0xAB", MA), D("0xCD", MN), P, S, M("0x79"), D("0xEF", MN), P, S, M("0x79"), D("0x12", MA), D("0x34", MN), P],
  [("pointer", ["0x08", "0x08", "0x01", "0x01", "0x01", "0x02", "0x03", "0x03", "0x03", "0x03", "0x04", "0x04", "0x04", "0x04", "0x05", "0x06", "0x06"])],
  "Register contents as left by Diagrams 6 to 8: registers 1, 2, 3 hold 0xAB, 0xCD, 0xEF and reg4_i, reg5_i are 0x12, 0x34. A read transfer continues from wherever the previous transfer left the pointer.")

bytelevel("Diagram 10 — an address byte with any other device address (here 0x3D: 0x7A write, 0x7B read) is not acknowledged; this device keeps sda_o at 1 and ignores everything until the next START",
  [S, M("0x7A", NO), M("0x00", NO), M("0x55", NO), P, S, M("0x7B", NO), ("0xFF", "4", NO), P],
  [("sda_o", ["1"] * 9), ("pointer", ["0x06"] * 9)],
  "No register and not the pointer is changed. In the second transfer nobody drives the line, so the master reads 0xFF.")

bytelevel("Diagram 11 — registers 8 to 255 read as 0x00 and writes to them are acknowledged and ignored; the pointer wraps from 255 to 0",
  [S, M("0x78"), M("0xFE"), M("0x01"), M("0x02"), M("0x03"), M("0x04"), P, S, M("0x78"), M("0xFE"), P, S, M("0x79"), D("0x00", MA), D("0x00", MA), D("0x03", MA), D("0x04", MA), D("0xCD", MN), P],
  [("pointer", ["0x06", "0x06", "0xFE", "0xFF", "0x00", "0x01", "0x02", "0x02", "0x02", "0x02", "0xFE", "0xFE", "0xFE", "0xFE", "0xFF", "0x00", "0x01", "0x02", "0x03", "0x03"]),
   ("reg0_o", ["0x89"] * 5 + ["0x03"] * 15),
   ("reg1_o", ["0xAB"] * 6 + ["0x04"] * 14)],
  "0x01 and 0x02 go to registers 254 and 255 and are ignored; 0x03 and 0x04 are written to registers 0 and 1. Register 2 still holds 0xCD.")

# D12 timing, 30-cycle columns
scl   = [1,1,0,0,1,1,0,0,1,1,0,0]
sdai  = [1,1,1,0,0,0,0,0,0,0,1,0]
sdao  = [1,1,1,1,1,1,0,0,0,0,1,1]
lab = labrow("bit", [("bit 1 = 1", 2, "4"), ("bit 0 = 0", 4, "4"), ("ACK by device", 4, "5"), ("next bit 7 = 0", 2, "7")])
emit("Diagram 12 — timing; here each column is 30 clk cycles, drawn at the master's fastest allowed timing",
     [{"name": "scl", "wave": comp(scl)}, {"name": "sda_i", "wave": comp(sdai)}, {"name": "sda_o", "wave": comp(sdao)}, lab],
     "The master guarantees: scl low for at least 60 clk cycles and high for at least 60; it changes the data line no earlier than 30 cycles after a falling edge of scl and no later than 30 cycles before the next rising edge; the data line is stable for at least 60 cycles before and after the edge that forms a START or STOP. This device changes sda_o only while scl is low, must have sda_o at its new value within 30 clk cycles of each falling edge of scl (also when it releases the line after an acknowledge bit or after the last bit of a byte it has sent), and holds it for as long as scl is high.")

# D13 glitches, 1-cycle columns
emit("Diagram 13 — glitch filter; here each column is one clk cycle. A pulse on scl or sda_i that lasts 4 clk cycles or fewer must be ignored: it is not a clock edge, not a START and not a STOP",
     [{"name": "scl",   "wave": comp([0]*5 + [1]*4 + [0]*5 + [1]*14)},
      {"name": "sda_i", "wave": comp([1]*19 + [0]*4 + [1]*5)},
      labrow("effect", [(None, 5, "x"), ("ignored: no bit clocked", 4, "9"), (None, 10, "x"), ("ignored: no START", 4, "9"), (None, 5, "x")])],
     "scl and sda_i are not synchronous to clk and may carry such glitches. Only the surroundings of each pulse are drawn: real levels from the master last at least 30 clk cycles (Diagram 12).")

# D14 reset
emit("Diagram 14 — reset during a transfer; each column is one clk cycle. rst is sampled on the rising edge of clk; the transfer in progress is abandoned and the data line is released",
     [{"name": "clk", "wave": "p......."},
      {"name": "rst", "wave": "0.1.0..."},
      {"name": "sda_o", "wave": "0..1...."}],
     "After reset the master keeps both lines released for at least 60 clk cycles before it starts a transfer with a START. The contents of registers 0 to 3 and of the pointer after reset are unspecified until they are written over the bus.")

text = "\n".join(out).rstrip() + "\n"
open(sys.argv[1], "w").write(text)
# checks
import re
for i, blk in enumerate(re.findall(r"```wavedrom\n(.*?)```", text, re.S), 1):
    d = json.loads(blk)
    lens = {len(s["wave"]) for s in d["signal"] if s}
    assert len(lens) == 1, (i, lens)
    for s in d["signal"]:
        if s and "data" in s:
            need = sum(ch in "=23456789" for ch in s["wave"])
            assert need == len(s["data"]), (i, s["name"], need, len(s["data"]))
    print("diagram", i, "ok,", lens.pop(), "columns")
print(len(text), "chars")
