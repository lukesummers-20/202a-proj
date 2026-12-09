S='/private/tmp/claude-501/s/295853787553/scratchpad/rca2_rest'
def patch(name, edits, out=None, nth=None):
    """edits: list of (old, new) -- old must be unique unless given as (old,new,k) for k-th occurrence (0-based)"""
    t=open(f'{S}/orig/{name}.sv').read()
    for e in edits:
        old,new=e[0],e[1]
        c=t.count(old)
        if len(e)==3:
            assert c>e[2],(name,old,c)
            parts=t.split(old); t=old.join(parts[:e[2]+1])+new+old.join(parts[e[2]+1:])
        else:
            assert c==1,(name,old,c)
            t=t.replace(old,new)
    open(f'{S}/patched/{out or name}.sv','w').write(t)
