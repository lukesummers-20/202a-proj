#!/usr/bin/env python3
# usage: p.py name old new [old new ...]  -- patches patched/name.sv (created from orig if absent); each old must occur exactly once
import sys,os,shutil
n=sys.argv[1]; d=os.path.dirname(os.path.abspath(__file__))
f=f"{d}/patched/{n}.sv"
if not os.path.exists(f): shutil.copy(f"{d}/orig/{n}.sv", f)
s=open(f).read()
a=sys.argv[2:]
for o,w in zip(a[::2],a[1::2]):
    c=s.count(o)
    if c!=1: sys.exit(f"'{o}' occurs {c} times")
    s=s.replace(o,w)
open(f,'w').write(s)
