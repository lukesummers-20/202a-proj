#!/usr/bin/env python3
"""Gather every final run into one table: runs/final/all_results.jsonl and runs/final/summary.csv.

For each run directory the rescored file (results_rescored.jsonl, see rescore.py) is used when present.
Each row gets:  set   easy (pilot problems) | hard (OpenCores-derived problems)
                pass_primary     current testbench, LAST code block of the response, code as written
                pass_firstblock  same but FIRST code block (the rule the runs were made with)
                pass_renamed     pass_primary with the `iff` identifier rename applied (sensitivity analysis)
The first/last block difference comes from lastblock.jsonl (rescore_lastblock.py).
Screening and sufficiency runs are not included (different purpose, and seeds overlap the matrix runs).
"""
import csv, glob, json, math
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
EASY = ["prio_enc8", "sync_fifo", "spi_slave_rx"]
HARD = ["i2c_slave", "spi_master", "uart_fifo", "i2c_master"]
FORMATS = ["prose", "table", "wave", "combined"]
RUNS = ["pilot", "haiku_fmt_*", "haiku_fmt2_*", "sonnet_fmt_*", "sonnet_fmt2_*", "gptoss_fmt_*", "gptoss_hard_*"]


def wilson(k, n, z=1.96):
    if n == 0:
        return (0.0, 0.0)
    p, d = k / n, 1 + z * z / n
    c, h = p + z * z / (2 * n), z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n))
    return ((c - h) / d, (c + h) / d)


def main():
    rows = []
    for pat in RUNS:
        for d in sorted((ROOT / "runs").glob(pat)):
            f = d / "results_rescored.jsonl"
            f = f if f.exists() else d / "results.jsonl"
            if not f.exists() or d.name.endswith("_logs"):
                continue
            lb = {}
            if (d / "lastblock.jsonl").exists():
                lb = {x["gen_id"]: x for x in map(json.loads, (d / "lastblock.jsonl").open())}
            for line in f.open():
                r = json.loads(line)
                if r.get("greedy") or r.get("dialect") != "sv" or r["problem"] not in EASY + HARD:
                    continue
                r["source_run"] = d.name
                r["set"] = "easy" if r["problem"] in EASY else "hard"
                r["pass_renamed"] = r["sim_status"] == "pass"
                r["pass_firstblock"] = r["pass_primary"] = r.get("sim_status_norename", r["sim_status"]) == "pass"
                if r["gen_id"] in lb:
                    x = lb[r["gen_id"]]
                    r["lastblock_design_path"] = x["design_path"]
                    r["pass_primary"], r["pass_renamed"] = x["status"] == "pass", x["status_renamed"] == "pass"
                rows.append(r)
    out = ROOT / "runs" / "final"
    out.mkdir(exist_ok=True)
    with (out / "all_results.jsonl").open("w") as f:
        for r in rows:
            f.write(json.dumps(r) + "\n")
    cell = defaultdict(lambda: [0, 0, 0, 0])
    for r in rows:
        for key in ((r["model"], r["set"], r["problem"], r["format"]), (r["model"], r["set"], "ALL", r["format"])):
            c = cell[key]
            c[0] += 1; c[1] += r["pass_primary"]; c[2] += r["pass_renamed"]; c[3] += r["pass_firstblock"]
    with (out / "summary.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["model", "set", "problem", "format", "n", "pass", "rate", "ci_lo", "ci_hi", "pass_with_iff_rename", "pass_first_block"])
        for (m, s, p, fmt), (n, k, k2, k3) in sorted(cell.items(), key=lambda x: (x[0][0], x[0][1], x[0][2] == "ALL", x[0][2], FORMATS.index(x[0][3]))):
            lo, hi = wilson(k, n)
            w.writerow([m, s, p, fmt, n, k, f"{k / n:.3f}", f"{lo:.3f}", f"{hi:.3f}", k2, k3])
    for m in sorted({k[0] for k in cell}):
        for s in ("easy", "hard"):
            probs = [p for p in (EASY if s == "easy" else HARD) + ["ALL"] if any((m, s, p, f) in cell for f in FORMATS)]
            if not probs:
                continue
            print(f"\n{m}  [{s}]\n{'':14s}" + "".join(f"{f:>12s}" for f in FORMATS))
            for p in probs:
                print(f"{p:14s}" + "".join(f"{'%d/%d' % (cell[m, s, p, f][1], cell[m, s, p, f][0]):>12s}" for f in FORMATS))
    print(f"\n{len(rows)} samples -> {out / 'all_results.jsonl'}, {out / 'summary.csv'}")


if __name__ == "__main__":
    main()
