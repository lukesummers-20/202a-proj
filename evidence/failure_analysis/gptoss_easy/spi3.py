import json,re,subprocess,os,glob
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_easy'
def sim(p,s,wd):
    o=subprocess.run(['.venv/bin/python','scripts/simulate.py','--problem','spi_slave_rx','--design',p,'--sim',s,'--timeout','120','--workdir',wd],capture_output=True,text=True).stdout
    j=json.loads([l for l in o.splitlines() if l.startswith('{')][-1]); return j['status'],(j['first_assert'] or '')[-80:]
def R(a,b,cnt=1,rx=False):
    def f(s):
        n=len(re.findall(a,s)) if rx else s.count(a)
        assert n>=1,(a,n)
        return re.sub(a,b,s) if rx else s.replace(a,b)
    return f
M={
 ('combined_c0',3):[R(r'always_comb begin\s*valid = 1\'b0;\s*end','',rx=True)],
 ('combined_c1',2):[R('{mosi_sync1, shift_reg[6:1]}','{shift_reg[5:0], mosi_sync1}')],
 ('prose_c0',1):[R(r"assign valid = 1'b0;[^\n]*",'',rx=True)],
 ('table_c0',6):[R(r"assign valid = 1'b0;[^\n]*",'',rx=True)],
 ('wave_c1',1):[R(r"assign valid = 1'b0;[^\n]*",'',rx=True)],
 ('prose_c0',3):[R(r"\n\s*logic sclk_rising;\n",'\n',rx=True),R('always_ff @(posedge clk) begin','logic sclk_rising;\n always_ff @(posedge clk) begin')],
 ('prose_c1',8):[R(r"shift_d = 8'd0;(\s*// clear shift register for next byte)",r'\1',rx=True)],
 ('prose_c2',2):[R('sclk_sync[1] & ~sclk_sync[0]','sclk_sync[0] & ~sclk_sync[1]'),
                 R("assign valid = (cur_state == S_RX) && sclk_rising && (bit_cnt == 3'd7);","always_ff @(posedge clk) valid <= rst_n && (cur_state == S_RX) && sclk_rising && (bit_cnt == 3'd7);")],
 ('prose_c2',7):[R('sclk_sync_1 & ~sclk_sync_0','sclk_sync_0 & ~sclk_sync_1'),
                 R(r"logic cs_active   = ~cs_n_sync_1;",'cs_active   = ~cs_n_sync_1;'),R("logic cs_inactive =  cs_n_sync_1;","cs_inactive =  cs_n_sync_1;"),
                 R("logic       valid_nxt;","logic       valid_nxt; logic cs_active, cs_inactive;")],
 ('table_c2',0):[R('end else if (!cs_active) begin','end else if (cs_active) begin')],
 ('wave_c0',3):[R('sclk_sync[1] && !sclk_sync[0]','sclk_sync[0] && !sclk_sync[1]'),R('cs_n_falling = !cs_n_sync[1] &&  cs_n_sync[0]','cs_n_falling = !cs_n_sync[0] &&  cs_n_sync[1]'),R('cs_n_rising  =  cs_n_sync[1] && !cs_n_sync[0]','cs_n_rising  =  cs_n_sync[0] && !cs_n_sync[1]')],
}
out={}
for (run,s),ps in M.items():
    f=glob.glob(f'runs/gptoss_fmt_spi_slave_rx_{run}/designs/*/s{s}_*.sv')[0]
    src=open(f).read()
    # also partial variants for multi-patch
    variants={'all':ps}
    if len(ps)>1 and (run,s) in [('prose_c2',2),('wave_c0',3)]:
        for i,p in enumerate(ps): variants[f'only{i}']=[p]
    if (run,s)==('prose_c2',7): variants['syntax_only']=ps[1:]
    for vn,pp in variants.items():
        t=src
        for p in pp: t=p(t)
        d=f'{S}/spi/manual_{run}_s{s}'; os.makedirs(d,exist_ok=True)
        a=f'{d}/{vn}.sv'; open(a,'w').write(t)
        out[f'{run}_s{s}_{vn}']=(sim(a,'verilator',d+'/wv_'+vn),sim(a,'icarus',d+'/wi_'+vn))
        print(run,s,vn,out[f'{run}_s{s}_{vn}'],flush=True)
json.dump(out,open(S+'/spi3_results.json','w'),indent=1)
