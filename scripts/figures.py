#!/usr/bin/env python3
"""Figures for the website and slides, from runs/final/ (run collect.py, contrasts.py and
tools/merge_failure_labels.py first). Writes PNG (200 dpi) and SVG to docs/figures/.

  fig_passrate_heatmap   pass@1 for every model x problem x format cell
  fig_format_pooled      pass@1 per format with Wilson 95% intervals, for the four informative model/set groups
  fig_format_linked      the errors whose frequency depends on the spec format
  fig_failure_causes     what the failures are, per model/set
"""
import csv, json, math
from collections import defaultdict, Counter
from pathlib import Path
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap

ROOT = Path(__file__).resolve().parents[1]
FIN, OUT = ROOT / "runs" / "final", ROOT / "docs" / "figures"
FORMATS = ["prose", "table", "wave", "combined"]
FLABEL = {"prose": "Prose", "table": "Table", "wave": "Waveform", "combined": "Combined"}
COL = {"prose": "#257de0", "table": "#f47230", "wave": "#00b894", "combined": "#f2a600"}   # validated categorical order
INK, MUTED, GRID = "#191919", "#666666", "#e4e4e4"
SEQ = LinearSegmentedColormap.from_list("seq", ["#ffffff", "#cce3fd", "#84b9f3", "#338ced", "#1757ac", "#0e3d7e"])
MODELS = [("claude-opus-5-5", "Opus 5.5"), ("claude-sonnet-5-5", "Sonnet 5.5"), ("claude-haiku-5-5", "Haiku 5.5"),
          ("openai/gpt-oss-120b", "gpt-oss-120b")]
EASY, HARD = ["prio_enc8", "sync_fifo", "spi_slave_rx"], ["i2c_slave", "spi_master", "uart_fifo", "i2c_master"]
plt.rcParams.update({"font.family": "Helvetica", "font.size": 10, "axes.edgecolor": GRID, "text.color": INK,
                     "axes.labelcolor": MUTED, "xtick.color": MUTED, "ytick.color": MUTED, "svg.fonttype": "none"})


def wilson(k, n, z=1.96):
    p, d = k / n, 1 + z * z / n
    c, h = p + z * z / (2 * n), z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n))
    return (c - h) / d, (c + h) / d


def save(fig, name):
    OUT.mkdir(parents=True, exist_ok=True)
    fig.savefig(OUT / f"{name}.png", dpi=200, bbox_inches="tight", facecolor="white")
    fig.savefig(OUT / f"{name}.svg", bbox_inches="tight", facecolor="white")
    plt.close(fig)
    print("wrote", OUT / f"{name}.png")


def load():
    cell = defaultdict(lambda: [0, 0])
    for line in (FIN / "all_results.jsonl").open():
        r = json.loads(line)
        for p in (r["problem"], "ALL:" + r["set"]):
            c = cell[r["model"], p, r["format"]]
            c[0] += r["pass_primary"]; c[1] += 1
    return cell


def heatmap(cell):
    probs = EASY + HARD
    fig, axes = plt.subplots(1, 4, figsize=(11.5, 3.6), sharey=True, gridspec_kw={"wspace": 0.06})
    for ax, (mid, mname) in zip(axes, MODELS):
        ax.set_title(mname, fontsize=11, color=INK, pad=8, fontweight="bold")
        for i, p in enumerate(probs):
            for j, f in enumerate(FORMATS):
                k, n = cell.get((mid, p, f), (0, 0))
                if n == 0:
                    ax.add_patch(plt.Rectangle((j, i), 1, 1, facecolor="#f4f4f4", edgecolor="white", lw=2))
                    ax.text(j + .5, i + .5, "not run", ha="center", va="center", fontsize=7, color="#9a9a9a")
                    continue
                r = k / n
                ax.add_patch(plt.Rectangle((j, i), 1, 1, facecolor=SEQ(r), edgecolor="white", lw=2))
                ax.text(j + .5, i + .5, f"{k}/{n}", ha="center", va="center", fontsize=8.5,
                        color="white" if r > 0.55 else INK)
        ax.axhline(len(EASY), color=INK, lw=0.8)
        ax.set_xlim(0, 4); ax.set_ylim(len(probs), 0)
        ax.set_xticks([x + .5 for x in range(4)]); ax.set_xticklabels([FLABEL[f] for f in FORMATS], fontsize=8)
        ax.set_yticks([y + .5 for y in range(len(probs))]); ax.set_yticklabels(probs, fontsize=9, color=INK, family="Menlo")
        ax.tick_params(length=0)
        for s in ax.spines.values(): s.set_visible(False)
    axes[0].text(-1.75, 1.5, "easy", rotation=90, va="center", ha="center", color=MUTED, fontsize=9)
    axes[0].text(-1.75, 5.0, "hard", rotation=90, va="center", ha="center", color=MUTED, fontsize=9)
    fig.suptitle("Designs passing the testbench, of samples generated (darker = higher pass rate)", x=0.125, ha="left",
                 fontsize=11, color=INK, y=1.04)
    save(fig, "fig_passrate_heatmap")


def pooled(cell):
    groups = [("claude-sonnet-5-5", "hard", "Sonnet 5.5 · hard set"), ("claude-haiku-5-5", "hard", "Haiku 5.5 · hard set"),
              ("openai/gpt-oss-120b", "easy", "gpt-oss-120b · easy set"), ("openai/gpt-oss-120b", "hard", "gpt-oss-120b · hard set")]
    fig, ax = plt.subplots(figsize=(8.6, 3.9))
    for gi, (m, s, label) in enumerate(groups):
        for fi, f in enumerate(FORMATS):
            k, n = cell[m, "ALL:" + s, f]
            lo, hi = wilson(k, n)
            y = gi + (fi - 1.5) * 0.17
            ax.plot([lo * 100, hi * 100], [y, y], color=COL[f], lw=2, solid_capstyle="round")
            ax.plot(k / n * 100, y, "o", ms=8, color=COL[f], mec="white", mew=1.5)
            ax.text(hi * 100 + 1.5, y, f"{k}/{n}", va="center", fontsize=7.5, color=MUTED)
    ax.set_yticks(range(len(groups))); ax.set_yticklabels([g[2] for g in groups], color=INK, fontsize=10)
    ax.set_ylim(len(groups) - .45, -.55); ax.set_xlim(-2, 108); ax.set_xticks(range(0, 101, 20))
    ax.set_xlabel("pass@1, % (dot) with Wilson 95% interval (line)")
    ax.grid(axis="x", color=GRID, lw=0.8); ax.set_axisbelow(True); ax.tick_params(length=0)
    for s in ax.spines.values(): s.set_visible(False)
    hs = [plt.Line2D([], [], marker="o", color=COL[f], lw=2, ms=7, mec="white", label=FLABEL[f]) for f in FORMATS]
    ax.legend(handles=hs, ncol=4, frameon=False, loc="lower left", bbox_to_anchor=(0, 1.0), fontsize=9, handlelength=1.6)
    save(fig, "fig_format_pooled")


def linked():
    rows = json.loads((FIN / "format_linked_causes.json").read_text())["rows"]
    fig, ax = plt.subplots(figsize=(9.2, 4.3))
    for ri, r in enumerate(rows):
        for fi, f in enumerate(FORMATS):
            k, n = r["count"][fi], r["n"][fi]
            y = ri + (fi - 1.5) * 0.19
            ax.barh(y, k / n * 100, height=0.15, color=COL[f])
            ax.text(k / n * 100 + 1.2, y, f"{k}/{n}", va="center", fontsize=7.5, color=MUTED)
    ax.set_yticks(range(len(rows)))
    ax.set_yticklabels([f"{r['error']}\n{r['model']} · {r['problem']}" for r in rows], color=INK, fontsize=9, linespacing=1.35)
    ax.set_ylim(len(rows) - .45, -.55); ax.set_xlim(0, 112); ax.set_xticks(range(0, 101, 20))
    ax.set_xlabel("designs containing the error, %")
    ax.grid(axis="x", color=GRID, lw=0.8); ax.set_axisbelow(True); ax.tick_params(length=0)
    for s in ax.spines.values(): s.set_visible(False)
    hs = [plt.Rectangle((0, 0), 1, 1, color=COL[f], label=FLABEL[f]) for f in FORMATS]
    ax.legend(handles=hs, ncol=4, frameon=False, loc="lower left", bbox_to_anchor=(0, 1.0), fontsize=9, handlelength=1.2)
    save(fig, "fig_format_linked")


def causes():
    lab = [json.loads(l) for l in (FIN / "failure_labels.jsonl").open()]
    lab = [x for x in lab if x["fails_primary"]]
    groups = [("claude-haiku-5-5", "hard", "Haiku 5.5 · hard set"), ("openai/gpt-oss-120b", "easy", "gpt-oss-120b · easy set"),
              ("openai/gpt-oss-120b", "hard", "gpt-oss-120b · hard set")]
    nice = {"back-to-back-transfer": "hand-over between consecutive bytes", "iff-keyword": "keyword `iff` used as a name",
            "prescaler-or-timer": "prescaler / timer", "ack-polarity": "acknowledge polarity", "clock-stretching": "clock stretching",
            "bit-or-byte-framing": "bit / byte framing", "clock-domain-or-edge": "inverted clock-edge detector",
            "casez-x-wildcard": "`casez` with `x` wildcard", "multi-driven-comb-and-ff": "variable driven by two processes",
            "decl-after-statement": "declaration after a statement", "register-bit-order-reversed": "register bit order reversed",
            "rx-sample-point-one-bit-late": "receiver samples one bit late", "bit-order-or-shift": "bit order",
            "syntax-or-undeclared": "syntax / undeclared name", "fifo-flags-or-pointers": "FIFO flags",
            "fsm-other": "state machine stuck", "start-detect-dead-decl-initializer": "declaration initialiser as logic",
            "addr-bit-misalign": "address one bit off", "decl-init-as-assignment": "declaration initialiser as logic"}
    fig, axes = plt.subplots(1, 3, figsize=(12.5, 3.6), gridspec_kw={"wspace": 1.05})
    for ax, (m, s, title) in zip(axes, groups):
        c = Counter(x["category"] for x in lab if x["model"] == m and x["set"] == s)
        total = sum(c.values()); top = c.most_common(6); other = total - sum(v for _, v in top)
        names = [nice.get(k, k) for k, _ in top] + ["all other causes"]; vals = [v for _, v in top] + [other]
        ax.barh(range(len(vals)), vals, height=0.62, color=["#257de0"] * len(top) + ["#b9b9b9"])
        for i, v in enumerate(vals): ax.text(v + max(vals) * 0.02, i, str(v), va="center", fontsize=8.5, color=INK)
        ax.set_yticks(range(len(vals))); ax.set_yticklabels(names, fontsize=8.5, color=INK); ax.invert_yaxis()
        ax.set_title(f"{title}  ({total} failures)", fontsize=10, color=INK, loc="left", pad=8, fontweight="bold")
        ax.set_xlim(0, max(vals) * 1.18); ax.set_xticks([]); ax.tick_params(length=0)
        for sp in ax.spines.values(): sp.set_visible(False)
    save(fig, "fig_failure_causes")


if __name__ == "__main__":
    cell = load()
    heatmap(cell); pooled(cell); linked(); causes()
