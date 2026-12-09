import json, os, cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge
def v(s):
    try: return int(s.value)
    except ValueError: return 'x'
@cocotb.test(timeout_time=50, timeout_unit="ms")
async def probe(dut):
    out={}
    try:
        cocotb.start_soon(Clock(dut.clk,10,"ns").start())
        dut.rst.value=1; dut.tx_wr_i.value=0; dut.tx_data_i.value=0; dut.cts_i.value=0; dut.rxd_i.value=1; dut.rx_rd_i.value=0
        for _ in range(10): await RisingEdge(dut.clk)
        dut.rst.value=0
        for _ in range(130): await RisingEdge(dut.clk)
        out['idle']=dict(txd=v(dut.txd_o),full=v(dut.tx_full_o),empty=v(dut.rx_empty_o),rts=v(dut.rts_o))
        tr=[]; st={'c':0,'p':v(dut.txd_o)}
        async def mon():
            while True:
                await RisingEdge(dut.clk); st['c']+=1
                x=v(dut.txd_o)
                if x!=st['p']: tr.append((st['c'],x)); st['p']=x
        cocotb.start_soon(mon())
        await RisingEdge(dut.clk)
        dut.tx_wr_i.value=1; dut.tx_data_i.value=0x55
        await RisingEdge(dut.clk)
        dut.tx_wr_i.value=0
        for _ in range(1100): await RisingEdge(dut.clk)
        out['tx55']=tr[:24]
    except Exception as e: out['exc']=repr(e)[:200]
    json.dump(out,open(os.environ['PROBE_OUT'],'w'))
