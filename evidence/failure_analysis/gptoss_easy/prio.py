import json,re,subprocess,os,sys
from concurrent.futures import ThreadPoolExecutor
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_easy'
rows=[json.loads(l) for l in open(S+'/fails.jsonl')]
rows=[r for r in rows if r['problem']=='prio_enc8']
lit=re.compile(r"(\d*'[bB])([01xXzZ?_]+)")
def sim(p,s,wd):
    o=subprocess.run(['.venv/bin/python','scripts/simulate.py','--problem','prio_enc8','--design',p,'--sim',s,'--timeout','120','--workdir',wd],capture_output=True,text=True).stdout
    j=json.loads([l for l in o.splitlines() if l.startswith('{')][-1]); return j['status'],j['first_assert']
def job(r):
    src=open(r['design_path']).read()
    tag=f"{r['source_run']}_s{r['sample']}"
    n=[0]
    def rep(m):
        if re.search('[xX]',m.group(2)): n[0]+=1
        return m.group(1)+re.sub('[xX]','?',m.group(2))
    # only patch literals used as case-item labels (followed by : or ,) 
    pq=re.sub(lit.pattern+r"(?=\s*[:,])",rep,src)
    px=re.sub(r'\bcasez\b','casex',src)
    os.makedirs(f'{S}/prio/{tag}',exist_ok=True)
    a=f'{S}/prio/{tag}/q.sv'; b=f'{S}/prio/{tag}/casex.sv'
    open(a,'w').write(pq); open(b,'w').write(px)
    res={'tag':tag,'format':r['format'],'nlit':n[0],'orig':r['first_assert']}
    for nm,p in (('q',a),('casex',b)):
        for s in ('verilator','icarus'):
            res[f'{nm}_{s}']=sim(p,s,f'{S}/prio/{tag}/wd_{nm}_{s}')
    return res
with ThreadPoolExecutor(6) as ex: out=list(ex.map(job,rows))
json.dump(out,open(S+'/prio_results.json','w'),indent=1)
from collections import Counter
print(Counter((o['q_verilator'][0],o['q_icarus'][0],o['casex_verilator'][0],o['casex_icarus'][0]) for o in out))
for o in out:
    if o['q_verilator'][0]!='pass' or o['nlit']<7: print(o)
