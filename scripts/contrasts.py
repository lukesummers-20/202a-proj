#!/usr/bin/env python3
"""Format contrasts paired by problem, from runs/final/all_results.jsonl (build it with collect.py).

For each model x problem set and each pair of formats (A, B):
  diff   = mean over problems of (pass rate under A - pass rate under B); every problem weighs the same
  CI     = 95% percentile interval of a stratified bootstrap (samples resampled within each problem x format
           cell, 20000 replicates): uncertainty from sampling the model, with the problem set held fixed
  p      = two-sided stratified permutation test (format labels shuffled within each problem), same statistic
  p_holm = Holm-adjusted over the 6 pairs of that model x set
Then every single problem x pair is tested with Fisher's exact test and the nominally significant ones listed.
Writes runs/final/contrasts.csv.   --score pass_primary | pass_renamed | pass_firstblock
"""
import argparse, csv, itertools, json, math
from collections import defaultdict
from pathlib import Path
import numpy as np

ROOT = Path(__file__).resolve().parents[1]
FORMATS = ["prose", "table", "wave", "combined"]


def fisher(a, b, c, d):
    """two-sided Fisher exact p for [[a, b], [c, d]]"""
    n, r1, c1 = a + b + c + d, a + b, a + c
    pmf = lambda x: math.comb(c1, x) * math.comb(n - c1, r1 - x) / math.comb(n, r1)
    p0 = pmf(a)
    return min(1.0, sum(pmf(x) for x in range(max(0, r1 - (n - c1)), min(r1, c1) + 1) if pmf(x) <= p0 * (1 + 1e-9)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--score", default="pass_primary")
    ap.add_argument("--reps", type=int, default=20000)
    a = ap.parse_args()
    rng = np.random.default_rng(0)
    cells = defaultdict(list)
    for line in (ROOT / "runs" / "final" / "all_results.jsonl").open():
        r = json.loads(line)
        cells[r["model"], r["set"], r["problem"], r["format"]].append(int(r[a.score]))
    cells = {k: np.array(v) for k, v in cells.items()}
    groups = sorted({k[:2] for k in cells})
    out = []
    for model, st in groups:
        probs = sorted({k[2] for k in cells if k[:2] == (model, st)})
        tot = sum(len(cells[model, st, p, f]) for p in probs for f in FORMATS)
        ok = sum(int(cells[model, st, p, f].sum()) for p in probs for f in FORMATS)
        print(f"\n== {model} [{st}]  {ok}/{tot} pass, {len(probs)} problems ==")
        if ok in (0, tot):
            print("   no variation"); continue
        rows = []
        for A, B in itertools.combinations(FORMATS, 2):
            x = {p: (cells[model, st, p, A], cells[model, st, p, B]) for p in probs}
            stat = float(np.mean([u.mean() - v.mean() for u, v in x.values()]))
            boot = np.mean([rng.choice(u, (a.reps, len(u))).mean(1) - rng.choice(v, (a.reps, len(v))).mean(1)
                            for u, v in x.values()], axis=0)
            lo, hi = np.percentile(boot, [2.5, 97.5])
            perm = np.zeros(a.reps)
            for u, v in x.values():
                pool = np.concatenate([u, v])
                idx = np.argsort(rng.random((a.reps, len(pool))), axis=1)
                sh = pool[idx]
                perm += sh[:, :len(u)].mean(1) - sh[:, len(u):].mean(1)
            perm /= len(x)
            p = float((np.sum(np.abs(perm) >= abs(stat) - 1e-12) + 1) / (a.reps + 1))
            rows.append([A, B, stat, lo, hi, p])
        order = sorted(range(len(rows)), key=lambda i: rows[i][5])
        adj, run = [0.0] * len(rows), 0.0
        for rank, i in enumerate(order):
            run = max(run, min(1.0, rows[i][5] * (len(rows) - rank)))
            adj[i] = run
        print(f"   {'A - B':18s} {'diff':>7s} {'95% CI':>18s} {'p':>7s} {'p_holm':>7s}")
        for (A, B, stat, lo, hi, p), ph in zip(rows, adj):
            print(f"   {A + ' - ' + B:18s} {stat:+7.3f}   [{lo:+.3f}, {hi:+.3f}] {p:7.3f} {ph:7.3f}")
            out.append([model, st, "ALL", A, B, f"{stat:+.4f}", f"{lo:+.4f}", f"{hi:+.4f}", f"{p:.4f}", f"{ph:.4f}"])
        ntest = 0
        for p_ in probs:
            for A, B in itertools.combinations(FORMATS, 2):
                u, v = cells[model, st, p_, A], cells[model, st, p_, B]
                pv = fisher(int(u.sum()), len(u) - int(u.sum()), int(v.sum()), len(v) - int(v.sum()))
                ntest += 1
                out.append([model, st, p_, A, B, f"{u.mean() - v.mean():+.4f}", "", "", f"{pv:.4f}", ""])
                if pv < 0.05:
                    print(f"   single cell: {p_:13s} {A} {int(u.sum())}/{len(u)} vs {B} {int(v.sum())}/{len(v)}  Fisher p = {pv:.4f}")
        print(f"   ({ntest} single-problem tests; about {ntest * 0.05:.1f} expected below 0.05 by chance)")
    with (ROOT / "runs" / "final" / "contrasts.csv").open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["model", "set", "problem", "format_a", "format_b", "diff_a_minus_b", "ci_lo", "ci_hi", "p", "p_holm"])
        w.writerows(out)


if __name__ == "__main__":
    main()
