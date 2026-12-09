import sys,pyslang
def diags(path, allw=False):
    SyntaxTree = getattr(getattr(pyslang, "syntax", pyslang), "SyntaxTree")
    Compilation = getattr(getattr(pyslang, "ast", pyslang), "Compilation")
    DE = getattr(getattr(pyslang, "diagnostics", pyslang), "DiagnosticEngine", None) or getattr(pyslang, "DiagnosticEngine")
    tree = SyntaxTree.fromFile(path)
    comp = Compilation(); comp.addSyntaxTree(tree)
    out=[]
    for d in comp.getAllDiagnostics():
        if d.isError() or allw:
            sm=comp.sourceManager
            out.append((sm.getLineNumber(d.location), str(d.code), DE(sm).formatMessage(d)))
    return out
if __name__=='__main__':
    for p in sys.argv[1:]:
        for d in diags(p, True): print(d)
