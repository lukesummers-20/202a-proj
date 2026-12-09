import json, os, cocotb
from cocotb.clock import Clock
from probe_i2c_slave import P
@cocotb.test(timeout_time=2000, timeout_unit="ms")
async def sweep(dut):
    cocotb.start_soon(Clock(dut.clk,20,"ns").start())
    for sig in [dut.reg4_i,dut.reg5_i,dut.reg6_i,dut.reg7_i]: sig.value=0
    dut.scl.value=1; dut.sda_i.value=1; dut.rst.value=0
    p=P(dut); cocotb.start_soon(p.run())
    out={}
    for byte in range(256):
        await p.reset(); p.ev=[]; p.last=p.so(); p.mark('idle')
        await p.start()
        for i in range(8): await p.bit((byte>>(7-i))&1, i+1)
        a=await p.bit(1,9)
        await p.bit(1,10); await p.bit(1,11)
        await p.stop()
        if p.ev: out[f"0x{byte:02X}"]=dict(ack=a,ev=p.ev[:6])
    json.dump(out,open(os.environ['PROBE_OUT'],'w'))
