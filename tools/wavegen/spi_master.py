import json
out = []
def W(vals):
    """list of per-column values -> (wave, data). '0','1','x' literal; other strings are data labels."""
    wave, data, prev = "", [], None
    for v in vals:
        if v == prev: wave += "."
        elif v in ("0", "1", "x"): wave += v
        else: wave += "="; data.append(v)
        prev = v
    return wave, data
def row(name, vals):
    w, d = W(vals); r = {"name": name, "wave": w}
    if d: r["data"] = d
    return r
def diagram(title, rows, head=None, clk=False):
    n = len(rows[0][1])
    sig = []
    if clk: sig.append({"name": "clk_i", "wave": "p" + "." * (n - 1)})
    for r in rows:
        if r is None: sig.append({}); continue
        assert len(r[1]) == n, (title, r[0], len(r[1]), n)
        sig.append(row(*r))
    d = {"signal": sig}
    if head: d["head"] = {"text": head}
    lines = ["{ \"signal\": ["] + ["  " + json.dumps(s) + ("," if i < len(sig) - 1 else "") for i, s in enumerate(sig)]
    lines.append("]" + (",\n  \"head\": " + json.dumps(d["head"]) if head else "") + "\n}")
    out.append(f"**{title}**\n\n```wavedrom\n" + "\n".join(lines) + "\n```\n")
def reg(title, fields):
    assert sum(f[1] for f in fields) == 8
    body = ",\n".join("  " + json.dumps({"name": n, "bits": b}) for n, b in fields)
    out.append(f"**{title}**\n\n```wavedrom\n{{ \"reg\": [\n{body}\n], \"config\": {{ \"bits\": 8 }} }}\n```\n")
def seg(*pairs):
    v = []
    for val, n in pairs: v += [val] * n
    return v

out.append("""Design the module whose behavior is shown by the following register layouts and timing diagrams (WaveDrom notation). All logic is clocked on the rising edge of `clk_i`. In diagrams with a `clk_i` row each column is one `clk_i` cycle: inputs are sampled at the rising edge that ends the column and outputs change just after that edge. In diagrams with an `sck_o` row but no `clk_i` row each column is half an `sck_o` period. In diagrams with neither, each column is one step of a sequence and any amount of time may pass between steps. Rows named after a register or a status bit show the value a bus read would return. `x` means the value does not matter. Register layouts list bit 0 first.
""")

reg("Diagram 1 — SPCR, control register, address 0, read/write, reset value 0x10. SPIE enables the interrupt, SPE enables the core, CPOL and CPHA select the SPI mode, SPR is the lower half of the rate code. MSTR always reads 1 whatever is written; the reserved bit is stored and read back but has no function",
    [("SPR", 2), ("CPHA", 1), ("CPOL", 1), ("MSTR (reads 1)", 1), ("reserved", 1), ("SPE", 1), ("SPIE", 1)])
reg("Diagram 2 — SPSR, status register, address 1, reads 0x05 after reset. WFFULL, WFEMPTY, RFFULL, RFEMPTY are 1 when the 4-entry write FIFO is full or empty and the 4-entry read FIFO is full or empty; the two zero bits always read 0. A write to SPSR clears SPIF if written bit 7 is 1 and clears WCOL if written bit 6 is 1; a flag whose bit is written as 0 is unchanged and the other written bits are ignored",
    [("RFEMPTY", 1), ("RFFULL", 1), ("WFEMPTY", 1), ("WFFULL", 1), ("0", 2), ("WCOL", 1), ("SPIF", 1)])
reg("Diagram 3 — SPER, extension register, address 3, read/write, reset value 0x00. ESPR is the upper half of the rate code, ICNT sets the interrupt block size; the reserved bits are stored and read back. (Address 2 is the data register SPDR, 8 bits: a write puts the byte into the write FIFO, a read returns the oldest byte of the read FIFO and removes it)",
    [("ESPR", 2), ("reserved", 4), ("ICNT", 2)])

# D4 bus access
n = 8
diagram("Diagram 4 — bus accesses: a write of 0x2D to SPCR, then a read of SPCR, which returns 0x3D",
    [("cyc_i", seg(("0",1),("1",2),("0",1),("1",2),("0",2))),
     ("stb_i", seg(("0",1),("1",2),("0",1),("1",2),("0",2))),
     ("we_i",  seg(("x",1),("1",2),("x",1),("0",2),("x",2))),
     ("adr_i", seg(("x",1),("0 (SPCR)",2),("x",1),("0 (SPCR) ",2),("x",2))),
     ("dat_i", seg(("x",1),("0x2D",2),("x",5))),
     None,
     ("ack_o", seg(("0",2),("1",1),("0",2),("1",1),("0",2))),
     ("dat_o", seg(("x",5),("0x3D",1),("x",2)))],
    head="An access is in progress while cyc_i and stb_i are both 1. ack_o rises on the first rising clk_i edge that sees the access, is 1 for exactly one cycle per access and 0 at all other times; dat_o holds the register value while ack_o is 1. The host holds its signals until the rising edge at which it sees ack_o = 1, then drives cyc_i and stb_i to 0 for at least one cycle. Every access takes effect exactly once.", clk=True)

# D5 reset
diagram("Diagram 5 — reset: rst_i is asynchronous and active low",
    [("rst_i", seg(("0",2),("1",9))),
     ("cyc_i", seg(("0",2),("1",2),("0",1),("1",2),("0",1),("1",2),("0",1))),
     ("stb_i", seg(("0",2),("1",2),("0",1),("1",2),("0",1),("1",2),("0",1))),
     ("we_i",  seg(("x",2),("0",2),("x",1),("0",2),("x",1),("0",2),("x",1))),
     ("adr_i", seg(("x",2),("0 (SPCR)",2),("x",1),("1 (SPSR)",2),("x",1),("3 (SPER)",2),("x",1))),
     None,
     ("ack_o", seg(("0",3),("1",1),("0",2),("1",1),("0",2),("1",1),("0",1))),
     ("dat_o", seg(("x",3),("0x10",1),("x",2),("0x05",1),("x",2),("0x00",1),("x",1))),
     ("sck_o", seg(("0",11))),
     ("inta_o", seg(("0",11)))],
    head="While rst_i is 0, SPCR and SPER take their reset values 0x10 and 0x00, which disables the core (SPE = 0), and ack_o is 0.", clk=True)

# D6-9 modes
def mode(num, cpol, cpha):
    tx, rx = 0xA6, 0x3C
    idle, act = str(cpol), str(1 - cpol)
    tb = [f"{(tx >> i) & 1}" for i in range(7, -1, -1)]
    rb = [f"{(rx >> i) & 1}" for i in range(7, -1, -1)]
    N = 22
    sck = [idle, idle] + [act, idle] * 8 + [idle] * 4
    def bits(b, first, last_extra):
        v = ["x"] * N
        for k in range(8):
            for c in range(first + 2 * k, first + 2 * k + 2):
                v[c] = b[k]
        for c in range(first + 16, first + 16 + last_extra): v[c] = b[7]
        return v
    if cpha == 0:
        mosi = bits(tb, 1, 0); miso = bits(rb, 1, 0); miso[0] = rb[0]
        lab = ["x"] * N
        num_row = bits([f"bit {k}" for k in range(7, -1, -1)], 1, 0)
        head = ("CPHA = 0: the slave samples mosi_o on each leading edge, so bit 7 is on mosi_o before the first leading edge and each further bit is put out at a trailing edge. "
                "The slave puts its bit 7 on miso_i before the first leading edge and changes miso_i shortly after each trailing edge; the core takes each miso_i bit at a rising clk_i edge no earlier than the one that produces the leading edge and no later than the one that produces the trailing edge of that pulse.")
    else:
        mosi = bits(tb, 2, 0); miso = bits(rb, 2, 1)
        num_row = bits([f"bit {k}" for k in range(7, -1, -1)], 2, 0)
        head = ("CPHA = 1: the core puts each bit on mosi_o at a leading edge and the slave samples it on the trailing edge. "
                "The slave changes miso_i shortly after each leading edge and holds it until the next leading edge, or for at least half a period after the last trailing edge of the byte; the core takes each miso_i bit no earlier than the rising clk_i edge that produces the trailing edge of that pulse and no later than half a period after it.")
    head += (f" sck_o rests at the level of CPOL ({cpol}) between transfers; the leading edge of a pulse is the edge away from that level, the trailing edge the edge back to it. Both bytes are transferred most significant bit first. "
             "The received byte is in the read FIFO, with the flags updated, no later than half a period plus 4 clk_i cycles after the last sck_o edge of the byte. mosi_o between transfers does not matter.")
    rf = ["(empty)"] * 19 + ["0x3C"] * 3
    rfe = ["1"] * 19 + ["0"] * 3
    diagram(f"Diagram {num} — one transfer with CPOL = {cpol}, CPHA = {cpha}: the core sends 0xA6 and receives 0x3C (each column is half an sck_o period)",
        [("sck_o", sck), ("mosi_o", mosi), ("bit", num_row), ("miso_i", miso), None, ("read FIFO", rf), ("RFEMPTY", rfe)], head=head)
for i, (cpol, cpha) in enumerate([(0, 0), (0, 1), (1, 0), (1, 1)]): mode(6 + i, cpol, cpha)

# D10 clk-level single byte, divide by 4, mode 0 (from simulation of the reference)
N = 40
cyc = seg(("1",2),("0",38))
ack = seg(("0",1),("1",1),("0",38))
sck = ["0"] * N
for k in range(8):
    for c in (5 + 4 * k, 6 + 4 * k): sck[c] = "1"
tx = 0xA6
mosi = ["x"] * N
for k in range(8):
    for c in range(3 + 4 * k, 7 + 4 * k): mosi[c] = str((tx >> (7 - k)) & 1)
wfe = seg(("1",2),("0",2),("1",36))
rfe = seg(("1",36),("0",4))
spif = seg(("0",36),("1",4))
diagram("Diagram 10 — clock-accurate example: SPE = 1, CPOL = 0, CPHA = 0, rate code 0001 (one sck_o period = 4 clk_i cycles), ICNT = 0; the host writes 0xA6 to SPDR while no transfer is running",
    [("cyc_i", cyc), ("stb_i", cyc), ("we_i", seg(("1",2),("x",38))), ("adr_i", seg(("2 (SPDR)",2),("x",38))), ("dat_i", seg(("0xA6",2),("x",38))),
     None, ("ack_o", ack), ("sck_o", sck), ("mosi_o", mosi), ("WFEMPTY", wfe), ("RFEMPTY", rfe), ("SPIF", spif)],
    head="While SPE is 1 and the write FIFO is not empty the core removes the oldest byte and transfers it with eight sck_o pulses. The byte must have left the write FIFO (WFEMPTY = 1 again) no later than 4 clk_i cycles after the acknowledge of the write. Within one byte the number of clk_i cycles between any two consecutive sck_o edges is exactly half the period (here 2). "
         "The rate code is {ESPR, SPR}; it gives the sck_o period in clk_i cycles: 0000 = 2, 0001 = 4, 0010 = 8, 0011 = 32, 0100 = 64, 0101 = 16, 0110 = 128, 0111 = 256, 1000 = 512, 1001 = 1024, 1010 = 2048, 1011 = 4096; codes 1100 to 1111 are never used.", clk=True)

# D11 two bytes back to back, divide by 2, CPHA = 1 (from simulation)
N = 40
cyc = seg(("1",2),("0",1),("1",2),("0",35))
dat = seg(("0xC1",2),("x",1),("0x35",2),("x",35))
ack = seg(("0",1),("1",1),("0",2),("1",1),("0",35))
sck = ["0"] * N
for k in range(8): sck[3 + 2 * k] = "1"; sck[20 + 2 * k] = "1"
mosi = ["x"] * N
for k in range(8):
    for c in (3 + 2 * k, 4 + 2 * k): mosi[c] = str((0xC1 >> (7 - k)) & 1)
    for c in (20 + 2 * k, 21 + 2 * k): mosi[c] = str((0x35 >> (7 - k)) & 1)
byte = seg(("x",3),("0xC1",16),("x",1),("0x35",16),("x",4))
diagram("Diagram 11 — clock-accurate example: SPE = 1, CPOL = 0, CPHA = 1, rate code 0000 (one sck_o period = 2 clk_i cycles); the host writes 0xC1 and then 0x35 to SPDR",
    [("cyc_i", cyc), ("stb_i", cyc), ("we_i", seg(("1",2),("x",1),("1",2),("x",35))), ("adr_i", seg(("2 (SPDR)",2),("x",1),("2 (SPDR) ",2),("x",35))), ("dat_i", dat),
     None, ("ack_o", ack), ("sck_o", sck), ("mosi_o", mosi), ("byte", byte)],
    head="Transfers follow each other for as long as the write FIFO is not empty, in the order the bytes were written. The time between the last sck_o edge of one byte and the first sck_o edge of the next is not fixed, but it is at least half a period.", clk=True)

# D12 FIFO sequence
steps = ["write SPDR = A", "write SPDR = B", "write SPDR = C", "write SPDR = D", "4 transfers done", "read SPDR", "read SPDR ", "read SPDR  ", "read SPDR   "]
diagram("Diagram 12 — four bytes A, B, C, D written back to back; the slave returns W, X, Y, Z (each column is one step)",
    [("host", ["idle"] + steps),
     ("sent on mosi_o", seg(("x",1),("A, B, C, D in this order",4),("x",5))),
     ("dat_o with ack_o", seg(("x",6),("W",1),("X",1),("Y",1),("Z",1))),
     None,
     ("WFEMPTY", seg(("1",1),("x",4),("1",5))),
     ("RFFULL", seg(("0",5),("1",1),("0",4))),
     ("RFEMPTY", seg(("1",1),("x",4),("0",4),("1",1)))],
    head="Both FIFOs hold 4 bytes and return them in the order they went in. Each received byte is put into the read FIFO when its transfer is complete. The host never lets the read FIFO overflow and never reads SPDR while the read FIFO is empty.")

# D13 ICNT / SPIF / inta
st = ["enable, ICNT = 2", "transfer 1 done", "transfer 2 done", "transfer 3 done", "write SPCR: SPIE = 1", "write SPSR = 0x40", "write SPSR = 0x80", "transfer 4 done", "transfer 5 done", "transfer 6 done"]
diagram("Diagram 13 — interrupt flag with ICNT = 2 (a block is ICNT + 1 = 3 transfers); each column is one step",
    [("step", st),
     ("SPIF", seg(("0",3),("1",3),("0",3),("1",1))),
     ("SPIE", seg(("0",4),("1",6))),
     ("inta_o", seg(("0",4),("1",2),("0",3),("1",1)))],
    head="SPIF is set each time a block of ICNT + 1 transfers has completed, counting from the moment the core was enabled or from the end of the previous block; clearing SPIF does not affect the count. inta_o is 1 when SPIF and SPIE are both 1 and 0 otherwise, and may follow them with a delay of one clk_i cycle; setting SPIE while SPIF is already 1 raises inta_o. A write to SPSR with bit 7 = 0 leaves SPIF unchanged.")

# D14 WCOL
st = ["write SPDR = A", "write SPDR = B", "write SPDR = C", "write SPDR = D", "write SPDR = E", "write SPDR = F", "write SPSR = 0x80", "write SPSR = 0x40"]
diagram("Diagram 14 — write collision at a slow rate (the transfer of A is still running during every step); each column is one step",
    [("step", ["idle"] + st),
     ("bytes in write FIFO", ["0", "0 (A is being sent)", "1", "2", "3", "4", "unspecified", "unspecified ", "unspecified  "]),
     ("WFEMPTY", seg(("1",2),("0",4),("x",3))),
     ("WFFULL", seg(("0",5),("1",1),("x",3))),
     ("WCOL", seg(("0",6),("1",2),("0",1)))],
    head="WCOL is set when SPDR is written while the write FIFO is full. After such a write the contents of the write FIFO are unspecified, and the host will disable the core before using it again. A write to SPSR with bit 6 = 0 leaves WCOL unchanged.")

# D15 enable / disable clk level (from simulation)
diagram("Diagram 15 — clock-accurate example: enabling and disabling with CPOL = 1 (writes of 0x48 and then 0x08 to SPCR)",
    [("cyc_i", seg(("0",1),("1",2),("0",5),("1",2),("0",3))),
     ("stb_i", seg(("0",1),("1",2),("0",5),("1",2),("0",3))),
     ("we_i",  seg(("x",1),("1",2),("x",5),("1",2),("x",3))),
     ("adr_i", seg(("x",1),("0 (SPCR)",2),("x",5),("0 (SPCR) ",2),("x",3))),
     ("dat_i", seg(("x",1),("0x48",2),("x",5),("0x08",2),("x",3))),
     None,
     ("ack_o", seg(("0",2),("1",1),("0",6),("1",1),("0",3))),
     ("SPE",   seg(("0",3),("1",7),("0",3))),
     ("sck_o", seg(("0",3),("1",7),("0",3)))],
    head="While SPE is 0, sck_o is 0 whatever CPOL is. After SPE is set, sck_o must be at the level of CPOL within 2 clk_i cycles, and the host waits at least 4 cycles before writing data. The host changes CPOL, CPHA, the rate code and ICNT only in a write that leaves SPE at 0, or while SPE is 0.", clk=True)

# D16 disable flushes
st = ["2 bytes waiting, 1 received, SPIF = 1", "write SPCR: SPE = 0", "write SPDR = Q", "read SPCR, SPER", "write SPCR: SPE = 1", "(wait)", "write SPDR = R", "transfer done"]
diagram("Diagram 16 — disabling the core during a transfer (ICNT = 0); each column is one step",
    [("step", st),
     ("SPE", seg(("1",1),("0",3),("1",4))),
     ("SPSR", ["0x80", "0x05", "0x05 ", "0x05  ", "0x05   ", "0x05    ", "x", "0x84"]),
     ("sck_o", ["pulses", "0", "0 ", "0  ", "CPOL", "CPOL ", "pulses for R", "CPOL  "]),
     ("sent on mosi_o", seg(("x",6),("R only",1),("x",1)))],
    head="While SPE is 0 the core is disabled: both FIFOs are empty, SPIF and WCOL are 0, any transfer in progress is abandoned, the count of transfers towards SPIF starts again, writes to SPDR are ignored, and sck_o is 0. SPCR and SPER can be read and written as usual. Bytes that were waiting when the core was disabled are never sent.")

import sys
open(sys.argv[1], "w").write("\n".join(out))
