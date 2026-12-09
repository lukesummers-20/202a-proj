import json, os, re, cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge
from probe_i2c_slave import P
@cocotb.test(timeout_time=2000, timeout_unit="ms")
async def trace(dut):
    cocotb.start_soon(Clock(dut.clk,20,"ns").start())
    for sig in [dut.reg4_i,dut.reg5_i,dut.reg6_i,dut.reg7_i]: sig.value=0
    dut.scl.value=1; dut.sda_i.value=1; dut.rst.value=0
    p=P(dut); cocotb.start_soon(p.run())
    dut._discover_all()
    sigs={}
    for n,h in dut._sub_handles.items():
        try:
            if hasattr(type(h),'value') and len(h)<=8 and n not in('clk','rst','scl','sda_i') and not re.match(r'reg\d_[io]',n): sigs[n]=h
        except Exception: pass
    log={n:[] for n in sigs}; last={}
    async def mon():
        while True:
            await FallingEdge(dut.clk)
            for n,h in sigs.items():
                v=str(h.value)
                if last.get(n)!=v:
                    last[n]=v
                    if len(log[n])<400: log[n].append((p.lab,p.cyc-p.labcyc,v))
    await p.reset(); p.mark('idle')
    cocotb.start_soon(mon())
    await p.start()
    byte=0x78
    for i in range(8): await p.bit((byte>>(7-i))&1, i+1)
    a=await p.bit(1,9)
    await p.bit(0,10); await p.bit(0,11)
    json.dump(dict(ack=a,log=log),open(os.environ['PROBE_OUT'],'w'))
