#!/usr/bin/env python3
"""Re-simulate the stored designs of finished runs against the CURRENT testbench (no API calls).

  python scripts/rescore.py --problem i2c_master --runs 'haiku_fmt*_i2c_master_*' 'sonnet_fmt_i2c_master_*'
  python scripts/rescore.py --problem i2c_master --runs '...' --rename-iff

Writes runs/<run>/results_rescored.jsonl: every row of results.jsonl with
  sim_status_orig / first_assert_orig   the outcome recorded when the run was made
  sim_status / first_assert             the outcome with the current testbench (same simulator as before)
  renamed_iff                           True if the design was patched before simulating (--rename-iff)
  sim_status_norename                   with --rename-iff: the current-testbench outcome WITHOUT the patch

--rename-iff: a design that does not compile only because it uses the SystemVerilog keyword `iff` as a
signal name (the I2C master's IF flag) gets that identifier renamed to `if_flag_q` in a copy
(<design>.renamed.sv) and the copy is simulated. This is a sensitivity analysis, not the primary score:
the original file is left untouched and both outcomes are recorded.
"""
import argparse, json, re, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from simulate import run_isolated  # noqa: E402


def one(row, problem, rename, timeout):
    out = dict(row)
    out["sim_status_orig"], out["first_assert_orig"] = row.get("sim_status"), row.get("first_assert")
    out["renamed_iff"] = False
    dp = row.get("design_path")
    if not dp or not (ROOT / dp).exists():          # no code was extracted: nothing to simulate
        return out
    design, sim = ROOT / dp, row.get("sim") or "verilator"
    r = run_isolated(problem, str(design), sim=sim, timeout=timeout)
    out["sim_status"], out["first_assert"] = r["status"], r.get("first_assert")
    if rename:
        out["sim_status_norename"] = r["status"]
        code = design.read_text()
        if r["status"] == "compile_error" and "iff" in (r.get("first_assert") or "") and "if_flag_q" not in code:
            patched = design.with_suffix(".renamed.sv")
            patched.write_text(re.sub(r"\biff\b", "if_flag_q", code))
            r2 = run_isolated(problem, str(patched), sim=sim, timeout=timeout)
            out.update(sim_status=r2["status"], first_assert=r2.get("first_assert"), renamed_iff=True)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--problem", required=True)
    ap.add_argument("--runs", nargs="+", required=True, help="glob patterns under runs/")
    ap.add_argument("--rename-iff", action="store_true")
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--workers", type=int, default=6)
    a = ap.parse_args()
    dirs = sorted({d for pat in a.runs for d in (ROOT / "runs").glob(pat) if (d / "results.jsonl").exists()})
    for d in dirs:
        rows = [json.loads(l) for l in (d / "results.jsonl").open()]
        rows = [r for r in rows if r.get("problem") == a.problem]
        with ThreadPoolExecutor(a.workers) as ex:
            new = list(ex.map(lambda r: one(r, a.problem, a.rename_iff, a.timeout), rows))
        with (d / "results_rescored.jsonl").open("w") as f:
            for r in new:
                f.write(json.dumps(r) + "\n")
        was = sum(r["sim_status_orig"] == "pass" for r in new)
        now = sum(r["sim_status"] == "pass" for r in new)
        mid = sum(r.get("sim_status_norename", r["sim_status"]) == "pass" for r in new)
        print(f"{d.name:42s} n={len(new):3d}  original {was:2d}  relaxed tb {mid:2d}  + rename {now:2d}  "
              f"(renamed {sum(r['renamed_iff'] for r in new)})", flush=True)


if __name__ == "__main__":
    main()
