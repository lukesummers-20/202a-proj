import json,sys,re
def show(path,maxsig=40):
    o=json.load(open(path)); print(' ack=',o['ack'])
    for n,l in o['log'].items():
        if len(l)<=1: 
            print(f"   {n}: const {l[0][2] if l else '?'}"); continue
        if len(l)>60: print(f"   {n}: {len(l)} changes (busy)"); continue
        print(f"   {n}: "+' '.join(f"{a}+{b}:{int(c,2) if re.fullmatch('[01]+',c) else c}" for a,b,c in l[:26])+(' ...' if len(l)>26 else ''))
if __name__=='__main__':
    for p in sys.argv[1:]: print(p.split('/')[-1]); show(p)
