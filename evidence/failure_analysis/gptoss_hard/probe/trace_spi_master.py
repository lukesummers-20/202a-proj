import json, os, re, cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge
@cocotb.test(timeout_time=20, timeout_unit="ms")
async def trace(dut):
    cocotb.start_soon(Clock(dut.clk_i,10,"ns").start())
    dut.cyc_i.value=0; dut.stb_i.value=0; dut.we_i.value=0; dut.adr_i.value=0; dut.dat_i.value=0; dut.miso_i.value=1
    dut.rst_i.value=0
    for _ in range(4): await FallingEdge(dut.clk_i)
    dut.rst_i.value=1
    for _ in range(2): await FallingEdge(dut.clk_i)
    dut._discover_all(); sigs={}
    for n,h in dut._sub_handles.items():
        try:
            if hasattr(type(h),'value') and len(h)<=16 and n not in('clk_i','rst_i'): sigs[n]=h
        except Exception: pass
    log={n:[] for n in sigs}; last={}; st={'c':0}
    async def mon():
        while True:
            await FallingEdge(dut.clk_i); st['c']+=1
            for n,h in sigs.items():
                x=str(h.value)
                if last.get(n)!=x:
                    last[n]=x
                    if len(log[n])<60: log[n].append((st['c'],x))
    cocotb.start_soon(mon())
    async def cyc(adr,we,data):
        await FallingEdge(dut.clk_i)
        dut.cyc_i.value=1; dut.stb_i.value=1; dut.adr_i.value=adr; dut.we_i.value=we; dut.dat_i.value=data
        for i in range(4):
            await FallingEdge(dut.clk_i)
            try:
                if int(dut.ack_o.value)==1: break
            except ValueError: pass
        await FallingEdge(dut.clk_i)
        dut.cyc_i.value=0; dut.stb_i.value=0; dut.we_i.value=0
        await FallingEdge(dut.clk_i)
    await cyc(0,1,0x01); await cyc(3,1,0); await cyc(0,1,0x41)
    for _ in range(4): await FallingEdge(dut.clk_i)
    t0=st['c']; await cyc(2,1,0xA6)
    for _ in range(70): await FallingEdge(dut.clk_i)
    json.dump(dict(t0=t0,log=log),open(os.environ['PROBE_OUT'],'w'))
