import sys,pyslang
from pyslang.syntax import SyntaxTree
from pyslang.ast import Compilation
from pyslang.analysis import AnalysisManager
DiagnosticEngine = pyslang.DiagnosticEngine
def diags(path):
    tree = SyntaxTree.fromText(open(path).read())
    comp = Compilation(); comp.addSyntaxTree(tree)
    ds=list(comp.getAllDiagnostics())
    comp.freeze()
    am=AnalysisManager(); am.analyze(comp)
    ds+=list(am.getDiagnostics())
    sm=comp.sourceManager
    return [(sm.getLineNumber(d.location), str(d.code).replace('DiagCode(','').rstrip(')'), DiagnosticEngine(sm).formatMessage(d)) for d in ds if d.isError()]
if __name__=='__main__':
    for p in sys.argv[1:]:
        for d in diags(p): print(d)
