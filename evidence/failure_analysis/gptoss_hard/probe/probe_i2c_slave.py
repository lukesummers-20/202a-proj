import json, os, cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge
Q=30
class P:
    def __init__(s,dut):
        s.dut=dut; s.scl=1; s.sda=1; s.cyc=0; s.ev=[]; s.last=None; s.lab='idle'; s.labcyc=0; s.pscl=1
    def so(s):
        try: return int(s.dut.sda_o.value)
        except ValueError: return 'x'
    async def run(s):
        while True:
            await FallingEdge(s.dut.clk)
            s.cyc+=1
            v=s.so()
            if v!=s.last:
                s.ev.append((s.lab, s.cyc-s.labcyc, v)); s.last=v
            s.dut.scl.value=s.scl
            s.dut.sda_i.value = s.sda & (1 if v=='x' else v)
    def mark(s,lab): s.lab=lab; s.labcyc=s.cyc
    async def w(s,n): await ClockCycles(s.dut.clk,n)
    async def start(s):
        await s.w(2*Q); s.sda=0; s.mark('START'); await s.w(2*Q); s.scl=0; s.mark('F0'); await s.w(Q)
    async def bit(s,b,i):
        s.sda=b; await s.w(Q); s.scl=1; s.mark(f'R{i}'); await s.w(Q)
        v=s.sda & (1 if s.so()=='x' else s.so())
        await s.w(Q); s.scl=0; s.mark(f'F{i}'); await s.w(Q); return v
    async def reset(s):
        s.scl=1; s.sda=1; s.dut.rst.value=1; await s.w(8); s.dut.rst.value=0; await s.w(60)
    async def stop(s):
        s.sda=0; await s.w(Q); s.scl=1; await s.w(2*Q); s.sda=1; s.mark('STOP'); await s.w(2*Q)

@cocotb.test(timeout_time=200, timeout_unit="ms")
async def probe(dut):
    cocotb.start_soon(Clock(dut.clk,20,"ns").start())
    for sig in [dut.reg4_i,dut.reg5_i,dut.reg6_i,dut.reg7_i]: sig.value=0
    dut.scl.value=1; dut.sda_i.value=1; dut.rst.value=0
    p=P(dut); cocotb.start_soon(p.run())
    out={}
    for name,byte in [('0x78',0x78),('0x3C',0x3C),('0xF0',0xF0),('0x79',0x79)]:
        await p.reset(); p.ev=[]; p.last=p.so(); p.mark('idle')
        await p.start()
        acks=[]
        for i in range(8): await p.bit((byte>>(7-i))&1, i+1)
        acks.append(await p.bit(1,9))
        # second byte 0x00 (pointer) + ack
        for i in range(8): await p.bit(0 if name!='0x79' else 1, 10+i)
        acks.append(await p.bit(1,18))
        await p.stop()
        out[name]=dict(acks=acks, ev=p.ev[:40])
    json.dump(out,open(os.environ['PROBE_OUT'],'w'))
