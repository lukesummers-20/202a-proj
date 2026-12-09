#!/usr/bin/env python3
"""Sensitivity to the extraction rule: score the LAST code block of a response instead of the first.

  python scripts/rescore_lastblock.py --runs pilot 'haiku_fmt*' 'sonnet_fmt*' 'gptoss_fmt_*' 'gptoss_hard_*'

The system prompt asks for a single code block and the runner scores the first one. Some responses hold
a draft block followed by a corrected one. For every stored generation whose last module-bearing block
differs from the first, this writes the last block to <design>.lastblock.sv, simulates it against the
current testbench and records the outcome in runs/<run>/lastblock.jsonl (one row per affected gen_id).
Nothing existing is modified; collect.py merges the file. For compile errors caused by the `iff`
identifier the renamed outcome is recorded as well (status_renamed), as in rescore.py --rename-iff.
"""
import argparse, json, re, sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from simulate import run_isolated  # noqa: E402
from extract import extract  # noqa: E402


def one(g, design_path, multi, timeout):
    code, why = extract(g["response"], multi=multi, last=True)
    p = (ROOT / design_path).with_suffix(".lastblock.sv")
    p.write_text(code)
    r = run_isolated(g["problem"], str(p), sim="verilator", timeout=timeout)
    out = {"gen_id": g["gen_id"], "sample": g["sample"], "problem": g["problem"], "format": g["format"],
           "design_path": str(p.relative_to(ROOT)), "status": r["status"], "first_assert": r.get("first_assert"),
           "status_renamed": r["status"]}
    if r["status"] == "compile_error" and "iff" in (r.get("first_assert") or "") and "if_flag_q" not in code:
        q = p.with_suffix(".renamed.sv")
        q.write_text(re.sub(r"\biff\b", "if_flag_q", code))
        out["status_renamed"] = run_isolated(g["problem"], str(q), sim="verilator", timeout=timeout)["status"]
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", nargs="+", required=True, help="glob patterns under runs/")
    ap.add_argument("--timeout", type=int, default=300)
    ap.add_argument("--workers", type=int, default=6)
    a = ap.parse_args()
    multi = {d.name: "multi_module: true" in (d / "problem.yaml").read_text()
             for d in (ROOT / "problems").iterdir() if (d / "problem.yaml").exists()}
    total = flipped = 0
    for d in sorted({d for pat in a.runs for d in (ROOT / "runs").glob(pat)}):
        if not (d / "results.jsonl").exists() or not (d / "generations.jsonl").exists():
            continue
        f = d / "results_rescored.jsonl"
        res = {}
        for line in (f if f.exists() else d / "results.jsonl").open():
            r = json.loads(line)
            res[r["gen_id"]] = r
        todo = []
        for line in (d / "generations.jsonl").open():
            g = json.loads(line)
            r = res.get(g["gen_id"])
            if not r or not r.get("design_path") or g.get("dialect") != "sv":
                continue
            m = multi[g["problem"]]
            if extract(g["response"], multi=m, last=True)[0] != extract(g["response"], multi=m)[0]:
                todo.append((g, r))
        with ThreadPoolExecutor(a.workers) as ex:
            rows = list(ex.map(lambda t: one(t[0], t[1]["design_path"], multi[t[0]["problem"]], a.timeout), todo))
        with (d / "lastblock.jsonl").open("w") as fo:
            for row in rows:
                fo.write(json.dumps(row) + "\n")
        for row, (g, r) in zip(rows, todo):
            was = r.get("sim_status_norename", r["sim_status"])
            total += 1
            flipped += (was == "pass") != (row["status"] == "pass")
            print(f"{d.name:44s} s{g['sample']:<3d} {g['format']:9s} first block {was:14s} last block {row['status']:14s} "
                  f"{(row['first_assert'] or '')[:60]}", flush=True)
    print(f"{total} responses with differing first/last block; {flipped} change outcome")


if __name__ == "__main__":
    main()
