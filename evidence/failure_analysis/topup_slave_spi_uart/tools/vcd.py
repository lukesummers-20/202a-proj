import sys
def load(path):
    ids={}; changes=[]; t=0; scope=[]
    for line in open(path):
        line=line.strip()
        if not line: continue
        if line.startswith('$scope'): scope.append(line.split()[2])
        elif line.startswith('$upscope'): scope.pop()
        elif line.startswith('$var'):
            p=line.split(); ids.setdefault(p[3],[]).append('.'.join(scope[1:]+[p[4]]) if len(scope)>1 else p[4])
        elif line[0]=='#': t=int(line[1:])
        elif line[0] in '01xz' and len(line)>1 and not line.startswith('$'):
            changes.append((t,line[1:],line[0]))
        elif line[0]=='b':
            v,i=line[1:].split(); changes.append((t,i,v))
    return ids,changes
if __name__=='__main__':
    path=sys.argv[1]; names=sys.argv[2].split(','); t0=int(sys.argv[3]); t1=int(sys.argv[4])
    ids,ch=load(path)
    want={i:n for i,ns in ids.items() for n in ns if n in names}
    cur={}
    lastt=None
    for t,i,v in ch:
        if i in want:
            if 'x' not in v and len(v)>1: v=hex(int(v,2))
            cur[want[i]]=v
            if t0<=t<=t1: print(t//10000 if False else t, want[i], v)
