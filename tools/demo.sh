#!/bin/zsh
# Presentation walkthrough (about 2 minutes, no API calls, no network).
# One real model output is taken through the grading pipeline: it fails, the cause is one constant,
# and the same design with that constant corrected passes every test.
#   tools/demo.sh            run live
#   docs/demo_output.txt     saved output of this script (fallback)
cd "$(dirname "$0")/.." || exit 1
PY=.venv/bin/python
D=$(ls runs/sonnet_fmt_i2c_slave_prose/designs/*/s3_*.sv | grep -v lastblock | head -1)
FIX=$(mktemp -d)/i2c_slave_fixed.sv
show() { $PY -c "import json,sys; r=json.loads(sys.stdin.read()); print('   status      :', r['status']); print('   first failure:', r.get('first_assert') or '-')" }

echo "== 1. The same fact in three spec formats (problem i2c_slave) =="
echo "-- prose:";    grep -o "This device has the device address 0x3C\." problems/i2c_slave/spec_prose.md
echo "-- table:";    grep "Device address of this device" problems/i2c_slave/spec_table.md
echo "-- waveform:"; grep -m1 "Diagram 1" problems/i2c_slave/spec_wave.md
echo
echo "== 2. A design Sonnet 5.5 wrote from the PROSE spec =="
echo "   $D"
grep -n "7'h1E" "$D"
echo
echo "== 3. Grade it: cocotb testbench on Verilator (same testbench for every format) =="
$PY scripts/simulate.py --problem i2c_slave --design "$D" --sim verilator --timeout 300 | show
echo
echo "== 4. Change one constant (7'h1E -> 7'h3C) and grade again =="
sed "s/7'h1E/7'h3C/" "$D" > $FIX
diff "$D" $FIX
$PY scripts/simulate.py --problem i2c_slave --design $FIX --sim verilator --timeout 300 | show
echo
echo "== 5. How often each format produced this error (Sonnet 5.5, 30 designs per format) =="
for f in prose table wave combined; do
  k=$(grep -l "7'h1[eE]" runs/sonnet_fmt_i2c_slave_$f/designs/*/s*_????????.sv runs/sonnet_fmt2_i2c_slave_${f}_c*/designs/*/s*_????????.sv 2>/dev/null | wc -l | tr -d ' ')
  printf "   %-9s %s of 30 designs compare against 0x1E\n" $f $k
done
