import json,subprocess,sys,os
from concurrent.futures import ThreadPoolExecutor
ROOT='/Users/luke/Desktop/ucla/202a-proj'
def sim(job):
    problem,path,simu=job
    p=subprocess.run([ROOT+'/.venv/bin/python','scripts/simulate.py','--problem',problem,'--design',path,'--sim',simu,'--timeout','300'],cwd=ROOT,capture_output=True,text=True)
    try: r=json.loads([l for l in p.stdout.splitlines() if l.startswith('{')][-1])
    except Exception: r={'status':'tool_error','first_assert':p.stderr[-200:]}
    return dict(problem=problem,path=path,sim=simu,status=r['status'],first_assert=r['first_assert'])
def run(jobs,n=6):
    with ThreadPoolExecutor(n) as ex: return list(ex.map(sim,jobs))
if __name__=='__main__':
    # args: out.json then triples problem path sim
    a=sys.argv[2:]; jobs=[tuple(a[i:i+3]) for i in range(0,len(a),3)]
    res=run(jobs); json.dump(res,open(sys.argv[1],'w'),indent=0)
    for r in res: print(r['problem'],os.path.basename(r['path']),r['sim'],r['status'],'|',(r['first_assert'] or '')[:150])
