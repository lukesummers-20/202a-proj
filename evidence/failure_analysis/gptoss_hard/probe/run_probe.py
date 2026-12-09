import sys,os,json,subprocess,tempfile
from pathlib import Path
# usage: run_probe.py <top> <test_module> <design> <out.json>
top,mod,design,out=sys.argv[1:5]
from cocotb_tools.runner import get_runner
os.environ["PYTHON3"]=sys.executable
vb=str(Path(sys.executable).parent); os.environ["PATH"]=vb+os.pathsep+os.environ["PATH"]
here=str(Path(__file__).parent)
os.environ["PYTHONPATH"]=here+os.pathsep+os.environ.get("PYTHONPATH",""); sys.path.insert(0,here)
wd=Path(tempfile.mkdtemp(prefix="probe_"))
r=get_runner("verilator")
r.build(sources=[design],hdl_toplevel=top,build_dir=str(wd/"sb"),build_args=["-Wno-fatal","--timing","-Wno-WIDTH","-Wno-UNUSED","-Wno-BLKANDNBLK","--public-flat-rw"],always=True,log_file=str(wd/"build.log"),timescale=("1ns","1ps"))
r.test(hdl_toplevel=top,test_module=mod,build_dir=str(wd/"sb"),test_dir=str(wd),log_file=str(wd/"test.log"),extra_env={"PROBE_OUT":out,"COCOTB_LOG_LEVEL":"INFO"},timescale=("1ns","1ps"))
print("WD",wd)
