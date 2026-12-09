import json,re,subprocess,os,sys,itertools
from concurrent.futures import ThreadPoolExecutor
S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_gptoss_easy'
rows=[json.loads(l) for l in open(S+'/fails.jsonl')]
rows=[r for r in rows if r['problem']=='spi_slave_rx']
prev={o['tag']:o for o in json.load(open(S+'/spi_results.json'))}
ID=r'[A-Za-z_]\w*(?:\[\d\])?'
pat=re.compile(r'(sclk_ris\w*\s*<?=\s*\(?\s*)(\(?)([~!]?)\s*('+ID+r')(\)?\s*(?:&&|&)\s*\(?)([~!]?)\s*('+ID+')')
def swap(src):
    m=pat.search(src)
    if not m: return src
    new=m.group(1)+m.group(2)+m.group(6)+m.group(4)+m.group(5)+m.group(3)+m.group(7)
    return src[:m.start()]+new+src[m.end():]
def bito(src):
    return re.sub(r'\{\s*([\w\[\]]+)\s*,\s*(\w+)\s*\[7:1\]\s*\}',r'{\2[6:0], \1}',src)
def decl(src):
    def rep(m):
        if not re.search(r'[A-Za-z_]',re.sub(r"\d*'[bdhBDH][0-9a-fA-F_xXzZ]+",'',m.group(4))): return m.group(0)
        return f"{m.group(1)}logic {m.group(2) or ''}{m.group(3)}; assign {m.group(3)} = {m.group(4)};"
    return re.sub(r'(?m)^(\s*)logic\s+(\[[^\]]+\]\s*)?(\w+)\s*=\s*([^;]+);',rep,src)
P={'swap':swap,'bitorder':bito,'declinit':decl}
def sim(p,s,wd):
    o=subprocess.run(['.venv/bin/python','scripts/simulate.py','--problem','spi_slave_rx','--design',p,'--sim',s,'--timeout','120','--workdir',wd],capture_output=True,text=True).stdout
    j=json.loads([l for l in o.splitlines() if l.startswith('{')][-1]); return j['status'],(j['first_assert'] or '')[-80:]
def job(r):
    src=open(r['design_path']).read()
    tag=f"{r['source_run']}_s{r['sample']}"
    res={'tag':tag,'format':r['format'],'orig':(r['first_assert'] or '')[-60:],'applicable':[k for k,f in P.items() if f(src)!=src],'tried':{}}
    if prev[tag].get('verilator',[''])[0]=='pass':
        res['fix']=['swap']; return res
    app=res['applicable']
    for n in range(1,len(app)+1):
        for combo in itertools.combinations(app,n):
            if combo==('swap',): res['tried']['swap']=prev[tag]['verilator']; continue
            s=src
            for k in combo: s=P[k](s)
            d=f'{S}/spi/{tag}'; os.makedirs(d,exist_ok=True)
            nm='_'.join(combo); a=f'{d}/{nm}.sv'; open(a,'w').write(s)
            st=sim(a,'verilator',f'{d}/wd_{nm}')
            res['tried'][nm]=st
            if st[0]=='pass': res['fix']=list(combo); return res
    res['fix']=None; return res
with ThreadPoolExecutor(6) as ex: out=list(ex.map(job,rows))
json.dump(out,open(S+'/spi2_results.json','w'),indent=1)
from collections import Counter
print(Counter((o['format'],str(o['fix'])) for o in out))
for o in out:
    if o['fix']!=['swap']: print(o['tag'][15:],'|',o['orig'][-38:],'|',o['fix'],'|',o['tried'] if not o['fix'] else '')
