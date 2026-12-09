import json, os, cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge
def v(s):
    try: return int(s.value)
    except ValueError: return 'x'
@cocotb.test(timeout_time=20, timeout_unit="ms")
async def probe(dut):
    out={}
    try:
        cocotb.start_soon(Clock(dut.clk_i,10,"ns").start())
        dut.cyc_i.value=0; dut.stb_i.value=0; dut.we_i.value=0; dut.adr_i.value=0; dut.dat_i.value=0; dut.miso_i.value=1
        dut.rst_i.value=0
        for _ in range(4): await FallingEdge(dut.clk_i)
        dut.rst_i.value=1
        for _ in range(2): await FallingEdge(dut.clk_i)
        async def cyc(adr,we,data):
            await FallingEdge(dut.clk_i)
            dut.cyc_i.value=1; dut.stb_i.value=1; dut.adr_i.value=adr; dut.we_i.value=we; dut.dat_i.value=data
            n=0; ack=None; d0=None
            for i in range(6):
                await FallingEdge(dut.clk_i); n+=1
                if v(dut.ack_o)==1: ack=n; d0=v(dut.dat_o); break
            await FallingEdge(dut.clk_i); d1=v(dut.dat_o)
            dut.cyc_i.value=0; dut.stb_i.value=0; dut.we_i.value=0
            await FallingEdge(dut.clk_i); a2=v(dut.ack_o); d2=v(dut.dat_o)
            await FallingEdge(dut.clk_i)
            return dict(ack_after=ack,dat_at_ack=d0,dat_next=d1,ack_after_end=a2,dat_after_end=d2)
        out['rst_ack']=v(dut.ack_o); out['rst_sck']=v(dut.sck_o)
        out['SPCR']=await cyc(0,0,0); out['SPSR']=await cyc(1,0,0); out['SPER']=await cyc(3,0,0)
        await cyc(0,1,0x2D); out['SPCR_rb']=await cyc(0,0,0)
        await cyc(0,1,0x01); await cyc(3,1,0x00)
        await cyc(0,1,0x41)
        for _ in range(4): await FallingEdge(dut.clk_i)
        out['SPSR_en']=await cyc(1,0,0)
        out['sck_idle']=v(dut.sck_o)
        edges=[]; bits=[]; st={'prev':v(dut.sck_o),'c':0,'on':True}
        async def mon():
            while st['on']:
                await FallingEdge(dut.clk_i); st['c']+=1
                s=v(dut.sck_o)
                if s!=st['prev']:
                    edges.append(st['c'])
                    if s==1: bits.append(v(dut.mosi_o))
                    st['prev']=s
        cocotb.start_soon(mon())
        w=await cyc(2,1,0xA6)
        for c in range(120): await FallingEdge(dut.clk_i)
        st['on']=False
        out['edges']=edges; out['mosi_bits']=bits; out['sck_end']=v(dut.sck_o)
        out['SPSR_after']=await cyc(1,0,0)
        out['SPDR']=await cyc(2,0,0)
    except Exception as e:
        out['exc']=repr(e)[:200]
    json.dump(out,open(os.environ['PROBE_OUT'],'w'))
