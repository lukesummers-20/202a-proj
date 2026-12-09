import json,re,subprocess,os,glob
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_easy'
def sim(p,s,wd):
    o=subprocess.run(['.venv/bin/python','scripts/simulate.py','--problem','sync_fifo','--design',p,'--sim',s,'--timeout','120','--workdir',wd],capture_output=True,text=True).stdout
    j=json.loads([l for l in o.splitlines() if l.startswith('{')][-1]); return j['status'],(j['first_assert'] or '')[-80:]
def R(a,b):
    def f(s):
        assert s.count(a)>=1,a
        return s.replace(a,b)
    return f
M={
 ('combined_c0',3):[R('full  <= (count == DEPTH);','full  <= ((count + (write_accepted ? 1\'b1 : 1\'b0) - (read_accepted  ? 1\'b1 : 1\'b0)) == DEPTH);'),R('empty <= (count == 0);','empty <= ((count + (write_accepted ? 1\'b1 : 1\'b0) - (read_accepted  ? 1\'b1 : 1\'b0)) == 0);')],
 ('combined_c1',5):[R('full  <= (cnt == DEPTH);','full  <= ((cnt + 3\'(wr_accept) - 3\'(rd_accept)) == DEPTH);'),R('empty <= (cnt == 0);','empty <= ((cnt + 3\'(wr_accept) - 3\'(rd_accept)) == 0);')],
 ('combined_c2',5):[R("full  <= (count == 3'd4);","full  <= ((count + 3'(write_accept) - 3'(read_accept)) == 3'd4);"),R("empty <= (count == 3'd0);","empty <= ((count + 3'(write_accept) - 3'(read_accept)) == 3'd0);")],
 ('wave_c2',1):[R("empty <= (cnt == 3'd0);","empty <= ((cnt + 3'(wr_accepted) - 3'(rd_accepted)) == 3'd0);"),R("full  <= (cnt == 3'd4);","full  <= ((cnt + 3'(wr_accepted) - 3'(rd_accepted)) == 3'd4);")],
 ('prose_c0',5):[R("cnt_next    = cnt - 3'd1;","cnt_next    = cnt_next - 3'd1;")],
 ('combined_c1',9):[R("            logic [CNT_W-1:0] count_next;\n",""),R("always_ff @(posedge clk) begin","logic [CNT_W-1:0] count_next;\n always_ff @(posedge clk) begin")],
 ('combined_c2',7):[R("            logic [2:0] next_count;\n",""),R("always_ff @(posedge clk) begin","logic [2:0] next_count;\n always_ff @(posedge clk) begin")],
 ('table_c2',7):[R("logic full_flag  = (cnt == 3'd4);","logic full_flag, empty_flag; full_flag  = (cnt == 3'd4);"),R("logic empty_flag = (cnt == 3'd0);","empty_flag = (cnt == 3'd0);")],
 ('table_c2',9):[R("logic full_cur   = (state.cnt == 3'd4);","full_cur   = (state.cnt == 3'd4);"),R("logic empty_cur  = (state.cnt == 3'd0);","empty_cur  = (state.cnt == 3'd0);"),R("logic write_accept;","logic write_accept, full_cur, empty_cur;")],
 ('wave_c0',7):[R("logic write_enable = wr_en","write_enable = wr_en"),R("logic read_enable  = rd_en","read_enable  = rd_en"),R("fifo_state_t state, next_state;","fifo_state_t state, next_state; logic write_enable, read_enable;")],
 ('wave_c1',3):[R("        full  = (cnt_next == DEPTH);\n        empty = (cnt_next == 0);\n","        full  = (cnt == DEPTH);\n        empty = (cnt == 0);\n")],
}
for (run,s),ps in M.items():
    f=glob.glob(f'runs/gptoss_fmt_sync_fifo_{run}/designs/*/s{s}_*.sv')[0]
    t=open(f).read()
    for p in ps: t=p(t)
    d=f'{S}/fifo/{run}_s{s}'; os.makedirs(d,exist_ok=True)
    a=f'{d}/p.sv'; open(a,'w').write(t)
    print(run,s,sim(a,'verilator',d+'/wv'),sim(a,'icarus',d+'/wi'),flush=True)
