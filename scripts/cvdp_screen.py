#!/usr/bin/env python3
"""Difficulty screen on NVIDIA CVDP spec-to-RTL problems, using each problem's ORIGINAL prompt and
its ORIGINAL cocotb harness (no Docker: the harness files are unpacked and run with this venv).

  python scripts/cvdp_screen.py --run-id cvdp_screen --model claude-haiku-5-5 --n 5
  python scripts/cvdp_screen.py --run-id cvdp_screen --model claude-opus-5-5 --n 5 --ids <id> <id> ...
  python scripts/cvdp_screen.py --run-id cvdp_screen --summary
  python scripts/cvdp_screen.py --run-id cvdp_screen2 --model claude-haiku-5-5 --problems hill_cipher apb_events
      (second screen: our own spec_prose.md + module header in the pipeline's prompt format, same CVDP harness)

Writes runs/<run_id>/generations.jsonl (raw responses), results.jsonl (one row per generation) and
prints passes per problem. Both stages resume: a (problem, model, sample) already present is skipped.
A design passes when every test in the problem's own test_runner.py passes on Icarus.

Dataset: external/cvdp/cvdp_v1.1.0_nonagentic_code_generation_no_commercial.jsonl
(huggingface.co/datasets/nvidia/cvdp-benchmark-dataset; CC BY 4.0 / Apache 2.0, see external/cvdp/NOTICE).
"""
import argparse, json, os, re, shutil, signal, subprocess, sys, threading, time, uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from generate import call_anthropic, call_openai, load_dotenv  # noqa: E402

DATA = ROOT / "external" / "cvdp" / "cvdp_v1.1.0_nonagentic_code_generation_no_commercial.jsonl"
SYSTEM = ("You are an expert digital hardware designer. Reply with the complete contents of the RTL file "
          "`{path}` in a single fenced code block. Do not include a testbench or any explanation.")
FENCE = re.compile(r"```[ \t]*[A-Za-z0-9_+-]*[ \t]*\n(.*?)```", re.S)
LOCK = threading.Lock()


def load(category="cid003"):
    rows = [json.loads(l) for l in DATA.open()]
    return {r["id"]: r for r in rows if category in (None, r["categories"][0])}


def extract_file(text):
    """Whole first fenced block that contains a module (helper modules are kept), else the span from
    the first `module` to the last `endmodule` of the raw text."""
    for b in FENCE.findall(text or ""):
        if re.search(r"\bmodule\b", b) and "endmodule" in b:
            return b.strip() + "\n"
    m = re.search(r"\bmodule\s+\w+.*\bendmodule\b", text or "", re.S)
    return m.group(0) + "\n" if m else None


def append(path, rec):
    with LOCK, open(path, "a") as f:
        f.write(json.dumps(rec) + "\n")


OVERRIDE = {}   # cvdp id -> (system, user, local problem id): our own prose spec in the pipeline's prompt format


def gen_one(prob, model, provider, sample, max_tokens, out):
    target = next(iter(prob["output"]["context"]))
    system, user, _ = OVERRIDE.get(prob["id"], (SYSTEM.format(path=target), prob["input"]["prompt"], None))
    t0 = time.time()
    try:
        call = call_anthropic if provider == "anthropic" else call_openai
        resp = call(system, user, model, 0.8, None, max_tokens)
    except Exception as e:  # keep going; the missing sample is retried on the next --resume run
        print(f"   API error {prob['id']} s{sample}: {str(e)[:120]}", flush=True)
        return
    append(out, {"gen_id": str(uuid.uuid4())[:8], "problem": prob["id"], "difficulty": prob["categories"][1],
                 "model": model, "model_version": resp.get("model_version"), "sample": sample,
                 "temperature": resp.get("temperature_used"), "usage": resp["usage"],
                 "stop_reason": resp.get("stop_reason"), "latency_s": round(time.time() - t0, 2),
                 "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "response": resp["text"]})


def run_harness(prob, code, work, timeout):
    """Unpack the problem's harness into `work`, drop the candidate at its expected path, run test_runner.py."""
    work = work.resolve()
    shutil.rmtree(work, ignore_errors=True)
    (work / "rundir").mkdir(parents=True)
    files = prob["harness"]["files"]
    for name, body in files.items():
        if name.startswith("src/") and name != "src/.env":
            p = work / name
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(body.replace("/code/", f"{work}/").replace('"/src/', f'"{work}/src/'))
    target = work / next(iter(prob["output"]["context"]))
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(code)
    env = dict(os.environ)
    for line in files["src/.env"].splitlines():
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip().replace("/code/", f"{work}/").replace("/src", f"{work}/src")
    venv_bin = str(Path(sys.executable).parent)
    env["PATH"] = venv_bin + os.pathsep + env.get("PATH", "")
    env["PYTHON3"] = sys.executable
    env["PYTHONPATH"] = f"{work}/src"
    env.pop("WAVE", None)   # the harness reads bool(os.getenv("WAVE")); waveforms are not needed here
    compose = "\n".join(l for l in files.get("docker-compose.yml", "").splitlines() if not l.strip().startswith("#"))
    if "pytest" in compose:
        cmd = [sys.executable, "-m", "pytest", "-s", "-o", f"cache_dir={work}/.cache", f"{work}/src/test_runner.py", "-v"]
    else:
        cmd = [sys.executable, f"{work}/src/test_runner.py"]
    t0 = time.time()
    # own process group, so a timeout also kills the simulator (vvp) that pytest started
    proc = subprocess.Popen(cmd, cwd=work / "rundir", env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                            text=True, start_new_session=True)
    try:
        out, _ = proc.communicate(timeout=timeout)
        status = "pass" if proc.returncode == 0 else "fail"
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        out, _ = proc.communicate()
        status = "timeout"
    (work / "harness.log").write_text(out)
    msg = None
    if status != "pass":
        logs = out + "".join(p.read_text(errors="ignore") for p in work.rglob("*.log") if p.name != "harness.log")
        if re.search(r"syntax error|I give up|Unknown module type|error\(s\) during elaboration|Unable to bind", logs):
            status = "compile_error"
            m = re.search(r".*(?:syntax error|error:).*", logs)
        else:
            m = re.search(r"AssertionError.*|.*Error.*", logs)
        msg = m.group(0).strip()[:240] if m else (out.strip().splitlines() or ["?"])[-1][:240]
    shutil.rmtree(work / "rundir", ignore_errors=True)
    return {"status": status, "first_error": msg, "wall_s": round(time.time() - t0, 1)}


def eval_one(g, prob, run_dir, timeout):
    code = extract_file(g["response"])
    row = {k: g.get(k) for k in ("gen_id", "problem", "difficulty", "model", "sample", "usage", "stop_reason")}
    if code is None:
        row.update(status="no_code", first_error=None, wall_s=0)
    else:
        work = run_dir / f"sim_{g['problem']}__{g['model']}__s{g['sample']}_{g['gen_id']}"
        d = run_dir / "designs" / g["problem"]
        d.mkdir(parents=True, exist_ok=True)
        (d / f"{g['model']}__s{g['sample']}_{g['gen_id']}.sv").write_text(code)
        row.update(run_harness(prob, code, work, timeout))
    append(run_dir / "results.jsonl", row)
    print(f"   {g['problem'][13:]:48s} {g['model']:18s} s{g['sample']} {row['status']:13s} {row['first_error'] or ''}"[:170],
          flush=True)


def summary(run_dir, probs):
    rows = [json.loads(l) for l in (run_dir / "results.jsonl").open()]
    models = sorted({r["model"] for r in rows})
    tab = {}
    for r in rows:
        c = tab.setdefault(r["problem"], {}).setdefault(r["model"], [0, 0])
        c[0] += r["status"] == "pass"
        c[1] += 1
    print(f"\n{'problem':50s} {'diff':7s} " + " ".join(f"{m[7:]:>10s}" for m in models))
    for pid in sorted(tab, key=lambda p: (probs[p]["categories"][1], [tab[p].get(m, [9, 1])[0] for m in models], p)):
        print(f"{pid[13:]:50s} {probs[pid]['categories'][1]:7s} " +
              " ".join(f"{'%d/%d' % tuple(tab[pid][m]) if m in tab[pid] else '-':>10s}" for m in models))
    for m in models:
        mine = [r for r in rows if r["model"] == m]
        print(f"{m}: {sum(r['status'] == 'pass' for r in mine)}/{len(mine)} pass, "
              f"{sum(r['usage']['input_tokens'] for r in mine)} in / {sum(r['usage']['output_tokens'] for r in mine)} out tokens")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-id", default="cvdp_screen")
    ap.add_argument("--model", default="claude-haiku-5-5")
    ap.add_argument("--provider", default="anthropic", choices=["anthropic", "openai"])
    ap.add_argument("--n", type=int, default=5)
    ap.add_argument("--ids", nargs="*", help="problem ids (default: every cid003 problem)")
    ap.add_argument("--difficulty", choices=["easy", "medium"])
    ap.add_argument("--problems", nargs="*", help="local problem ids: use our spec + header instead of the CVDP prompt")
    ap.add_argument("--format", default="prose")
    ap.add_argument("--dialect", default="sv")
    ap.add_argument("--max-tokens", type=int, default=16000)
    ap.add_argument("--workers", type=int, default=8)
    ap.add_argument("--sim-workers", type=int, default=6)
    ap.add_argument("--sim-timeout", type=int, default=180)
    ap.add_argument("--summary", action="store_true", help="only print the table")
    a = ap.parse_args()
    load_dotenv()
    probs = load()
    run_dir = ROOT / "runs" / a.run_id
    run_dir.mkdir(parents=True, exist_ok=True)
    if a.summary:
        return summary(run_dir, probs)
    ids = a.ids or sorted(probs)
    if a.problems:   # second screen: problems/<id>/spec_<format>.md + header, scored by the CVDP harness
        import yaml
        from generate import build_prompt
        ids = []
        for pid in a.problems:
            cid = yaml.safe_load((ROOT / "problems" / pid / "problem.yaml").read_text())["cvdp_id"]
            OVERRIDE[cid] = (*build_prompt(pid, a.format, a.dialect), pid)
            ids.append(cid)
    ids = [i for i in ids if not a.difficulty or probs[i]["categories"][1] == a.difficulty]
    gens_path = run_dir / "generations.jsonl"
    have = {(g["problem"], g["model"], g["sample"]) for g in map(json.loads, gens_path.open())} if gens_path.exists() else set()
    todo = [(i, s) for i in ids for s in range(a.n) if (i, a.model, s) not in have]
    print(f"[{a.run_id}] {len(todo)} generations to request from {a.model}", flush=True)
    with ThreadPoolExecutor(a.workers) as ex:
        list(ex.map(lambda t: gen_one(probs[t[0]], a.model, a.provider, t[1], a.max_tokens, gens_path), todo))
    res_path = run_dir / "results.jsonl"
    done = {json.loads(l)["gen_id"] for l in res_path.open()} if res_path.exists() else set()
    gens = [g for g in map(json.loads, gens_path.open())
            if g["gen_id"] not in done and g["model"] == a.model and g["problem"] in ids]
    print(f"[{a.run_id}] {len(gens)} designs to simulate", flush=True)
    with ThreadPoolExecutor(a.sim_workers) as ex:
        list(ex.map(lambda g: eval_one(g, probs[g["problem"]], run_dir, a.sim_timeout), gens))
    summary(run_dir, probs)


if __name__ == "__main__":
    main()
