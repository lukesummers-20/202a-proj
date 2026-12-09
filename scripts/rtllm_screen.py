#!/usr/bin/env python3
"""Difficulty screen on RTLLM v2.1, using each design's ORIGINAL description and ORIGINAL Verilog
testbench, compiled and run with Icarus. A design passes when the testbench prints
"Your Design Passed".

  python scripts/rtllm_screen.py --verified                       # sanity: RTLLM's own verified_*.v
  python scripts/rtllm_screen.py --run-id rtllm_screen --model claude-haiku-5-5 --n 5
  python scripts/rtllm_screen.py --run-id rtllm_screen --model claude-opus-5-5 --ids traffic_light calendar
  python scripts/rtllm_screen.py --run-id rtllm_screen --summary

Writes runs/<run_id>/generations.jsonl, results.jsonl, designs/. Both stages resume.
Benchmark: external/rtllm (git clone https://github.com/hkust-zhiyao/RTLLM, MIT licence).
"""
import argparse, json, os, re, shutil, signal, subprocess, sys, time, uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from generate import call_anthropic, call_openai, load_dotenv  # noqa: E402
from cvdp_screen import extract_file, append  # noqa: E402

BENCH = ROOT / "external" / "rtllm"
SYSTEM = ("You are an expert digital hardware designer. Reply with the complete Verilog source of the requested "
          "module in a single fenced code block. Do not include a testbench or any explanation.")


# Excluded by default: on Icarus the testbench does not compile (ring_counter) or RTLLM's own verified
# design fails it (radix2_div, clkgenerator), so a failure there says nothing about the candidate.
UNVALIDATED = {"ring_counter", "radix2_div", "clkgenerator"}


def load():
    probs = {}
    for d in sorted(BENCH.rglob("design_description.txt")):
        pdir = d.parent
        name = pdir.name
        probs[name] = {"id": name, "dir": pdir, "category": str(pdir.parent.relative_to(BENCH)),
                       "prompt": d.read_text(), "verified": next(pdir.glob("verified_*.v"))}
    return probs


def run_tb(prob, code, work, timeout=60):
    """Copy the design directory (testbench + data files), add the candidate, compile and run on Icarus."""
    work = work.resolve()
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    for f in prob["dir"].iterdir():
        if f.is_file() and not f.name.startswith("verified_") and f.name != "makefile":
            shutil.copy(f, work / f.name)
    (work / "candidate.v").write_text(code)
    t0 = time.time()
    c = subprocess.run(["iverilog", "-g2012", "-o", "sim.vvp", "testbench.v", "candidate.v"], cwd=work,
                       capture_output=True, text=True, timeout=120)
    if c.returncode != 0 and re.search(r"testbench\.v:\d+: (syntax|internal) error", c.stderr):
        # a few RTLLM testbenches use identifiers that are SystemVerilog keywords: retry as Verilog-2005
        c = subprocess.run(["iverilog", "-g2005", "-o", "sim.vvp", "testbench.v", "candidate.v"], cwd=work,
                           capture_output=True, text=True, timeout=120)
    if c.returncode != 0:
        msg = next((l for l in (c.stderr + c.stdout).splitlines() if "error" in l.lower()), c.stderr.strip()[:200])
        return {"status": "compile_error", "first_error": msg.replace(str(work) + "/", "")[:240], "wall_s": round(time.time() - t0, 1)}
    proc = subprocess.Popen(["vvp", "-n", "sim.vvp"], cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        proc.communicate()
        shutil.rmtree(work, ignore_errors=True)
        return {"status": "timeout", "first_error": f"no $finish within {timeout}s", "wall_s": round(time.time() - t0, 1)}
    ok = "Your Design Passed" in out
    lines = [l.strip() for l in out.splitlines() if l.strip() and "VCD" not in l and "$finish" not in l]
    msg = None if ok else next((l for l in lines if re.search(r"fail|error", l, re.I)), (lines or ["no output"])[-1])[:240]
    (work / "run.log").write_text(out[-20000:])
    for f in work.iterdir():
        if f.name not in ("run.log", "candidate.v"):
            f.unlink()
    return {"status": "pass" if ok else "fail", "first_error": msg, "wall_s": round(time.time() - t0, 1)}


def gen_one(prob, model, provider, sample, max_tokens, out):
    t0 = time.time()
    try:
        call = call_anthropic if provider == "anthropic" else call_openai
        resp = call(SYSTEM, prob["prompt"], model, 0.8, None, max_tokens)
    except Exception as e:
        print(f"   API error {prob['id']} s{sample}: {str(e)[:120]}", flush=True)
        return
    append(out, {"gen_id": str(uuid.uuid4())[:8], "problem": prob["id"], "category": prob["category"],
                 "model": model, "model_version": resp.get("model_version"), "sample": sample,
                 "temperature": resp.get("temperature_used"), "usage": resp["usage"],
                 "stop_reason": resp.get("stop_reason"), "latency_s": round(time.time() - t0, 2),
                 "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "response": resp["text"]})


def eval_one(g, prob, run_dir):
    code = extract_file(g["response"])
    row = {k: g.get(k) for k in ("gen_id", "problem", "category", "model", "sample", "usage", "stop_reason")}
    if code is None:
        row.update(status="no_code", first_error=None, wall_s=0)
    else:
        d = run_dir / "designs" / g["problem"]
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{g['model']}__s{g['sample']}_{g['gen_id']}.v").write_text(code)
        row.update(run_tb(prob, code, run_dir / f"sim_{g['problem']}__{g['model']}__s{g['sample']}_{g['gen_id']}"))
    append(run_dir / "results.jsonl", row)
    print(f"   {g['problem']:24s} {g['model']:18s} s{g['sample']} {row['status']:13s} {row['first_error'] or ''}"[:170], flush=True)


def summary(run_dir, probs):
    rows = [json.loads(l) for l in (run_dir / "results.jsonl").open()]
    models = sorted({r["model"] for r in rows})
    tab = {}
    for r in rows:
        c = tab.setdefault(r["problem"], {}).setdefault(r["model"], [0, 0])
        c[0] += r["status"] == "pass"
        c[1] += 1
    print(f"\n{'problem':24s} {'category':36s} " + " ".join(f"{m[7:]:>10s}" for m in models))
    for pid in sorted(tab, key=lambda p: ([tab[p].get(m, [9, 1])[0] for m in models], p)):
        print(f"{pid:24s} {probs[pid]['category']:36s} " +
              " ".join(f"{'%d/%d' % tuple(tab[pid][m]) if m in tab[pid] else '-':>10s}" for m in models))
    for m in models:
        mine = [r for r in rows if r["model"] == m]
        print(f"{m}: {sum(r['status'] == 'pass' for r in mine)}/{len(mine)} pass, "
              f"{sum(r['usage']['input_tokens'] for r in mine)} in / {sum(r['usage']['output_tokens'] for r in mine)} out tokens")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-id", default="rtllm_screen")
    ap.add_argument("--model", default="claude-haiku-5-5")
    ap.add_argument("--provider", default="anthropic", choices=["anthropic", "openai"])
    ap.add_argument("--n", type=int, default=5)
    ap.add_argument("--ids", nargs="*")
    ap.add_argument("--max-tokens", type=int, default=16000)
    ap.add_argument("--workers", type=int, default=8)
    ap.add_argument("--verified", action="store_true", help="run RTLLM's verified designs through the harness and exit")
    ap.add_argument("--summary", action="store_true")
    a = ap.parse_args()
    load_dotenv()
    probs = load()
    run_dir = ROOT / "runs" / a.run_id
    run_dir.mkdir(parents=True, exist_ok=True)
    if a.verified:
        bad = 0
        for pid, p in probs.items():
            # most verified files name the module verified_<name>; the testbench instantiates <name>
            r = run_tb(p, re.sub(r"\bverified_(\w+)", r"\1", p["verified"].read_text()), run_dir / f"sim_verified_{pid}")
            bad += r["status"] != "pass"
            print(f"{pid:24s} {r['status']:13s} {r['first_error'] or ''}"[:150])
        print(f"{len(probs) - bad}/{len(probs)} verified designs pass on Icarus")
        return
    if a.summary:
        return summary(run_dir, probs)
    ids = a.ids or [i for i in sorted(probs) if i not in UNVALIDATED]
    gens_path, res_path = run_dir / "generations.jsonl", run_dir / "results.jsonl"
    have = {(g["problem"], g["model"], g["sample"]) for g in map(json.loads, gens_path.open())} if gens_path.exists() else set()
    todo = [(i, s) for i in ids for s in range(a.n) if (i, a.model, s) not in have]
    print(f"[{a.run_id}] {len(todo)} generations to request from {a.model}", flush=True)
    with ThreadPoolExecutor(a.workers) as ex:
        list(ex.map(lambda t: gen_one(probs[t[0]], a.model, a.provider, t[1], a.max_tokens, gens_path), todo))
    done = {json.loads(l)["gen_id"] for l in res_path.open()} if res_path.exists() else set()
    gens = [g for g in map(json.loads, gens_path.open())
            if g["gen_id"] not in done and g["model"] == a.model and g["problem"] in ids]
    print(f"[{a.run_id}] {len(gens)} designs to simulate", flush=True)
    with ThreadPoolExecutor(6) as ex:
        list(ex.map(lambda g: eval_one(g, probs[g["problem"]], run_dir), gens))
    summary(run_dir, probs)


if __name__ == "__main__":
    main()
