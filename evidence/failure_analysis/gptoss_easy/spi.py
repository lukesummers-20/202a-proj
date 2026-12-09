import json,re,subprocess,os,sys
from concurrent.futures import ThreadPoolExecutor
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_easy'
rows=[json.loads(l) for l in open(S+'/fails.jsonl')]
rows=[r for r in rows if r['problem']=='spi_slave_rx']
ID=r'[A-Za-z_]\w*(?:\[\d\])?'
pat=re.compile(r'(sclk_ris\w*\s*<?=\s*\(?\s*)(\(?)([~!]?)\s*('+ID+r')(\)?\s*(?:&&|&)\s*\(?)([~!]?)\s*('+ID+')')
def sim(p,s,wd):
    o=subprocess.run(['.venv/bin/python','scripts/simulate.py','--problem','spi_slave_rx','--design',p,'--sim',s,'--timeout','120','--workdir',wd],capture_output=True,text=True).stdout
    j=json.loads([l for l in o.splitlines() if l.startswith('{')][-1]); return j['status'],(j['first_assert'] or '')[-80:]
def job(r):
    src=open(r['design_path']).read()
    tag=f"{r['source_run']}_s{r['sample']}"
    m=pat.search(src)
    res={'tag':tag,'format':r['format'],'orig':(r['first_assert'] or '')[-60:],'expr':m.group(0) if m else None}
    if m:
        new=m.group(1)+m.group(2)+m.group(6)+m.group(4)+m.group(5)+m.group(3)+m.group(7)
        p=src[:m.start()]+new+src[m.end():]
        os.makedirs(f'{S}/spi/{tag}',exist_ok=True)
        a=f'{S}/spi/{tag}/swap.sv'; open(a,'w').write(p)
        res['new']=new
        for s in ('verilator','icarus'):
            res[s]=sim(a,s,f'{S}/spi/{tag}/wd_{s}')
    return res
with ThreadPoolExecutor(6) as ex: out=list(ex.map(job,rows))
json.dump(out,open(S+'/spi_results.json','w'),indent=1)
for o in out: print(o['tag'][15:],'|',o['orig'][-38:],'|',o.get('expr'),'|',o.get('verilator'),'|',o.get('icarus'))
