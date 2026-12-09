#!/usr/bin/env python3
"""Build the prompt for one (problem, format, dialect) cell and query an LLM n times.
Every request/response is appended to runs/<run_id>/generations.jsonl before any processing.

Providers: mock (reference or mutant, no key) | openai (OPENAI_API_KEY; OPENAI_BASE_URL for
vLLM/Ollama-compatible endpoints) | anthropic (ANTHROPIC_API_KEY)
Keys may also be put in a git-ignored .env file at the repo root (KEY=value lines).

  python scripts/generate.py --problem spi_slave_rx --format table --dialect sv --print-prompt
"""
import argparse, hashlib, json, os, random, time, uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FORMATS = ["prose", "table", "wave", "combined"]
# dialect -> (instruction file, header file, code-fence language, design file suffix)
DIALECTS = {"v2001": ("dialect_v2001.txt", "header.v", "verilog", ".v"),
            "sv": ("dialect_sv.txt", "header.sv", "systemverilog", ".sv")}


def build_prompt(problem, fmt, dialect):
    pdir = ROOT / "problems" / problem
    # multi_module problems (problem.yaml) get a system prompt that allows helper modules in the same file;
    # every other problem keeps prompts/system.txt byte-for-byte, so earlier runs stay comparable
    multi = "multi_module: true" in (pdir / "problem.yaml").read_text()
    system = (ROOT / "prompts" / ("system_multi.txt" if multi else "system.txt")).read_text()
    dialect_file, header_file, lang, _ = DIALECTS[dialect]
    dialect_txt = (ROOT / "prompts" / dialect_file).read_text()
    header = (pdir / header_file).read_text()
    if fmt == "combined":
        spec = "\n\n".join(
            f"## {name.capitalize()} description\n\n" + (pdir / f"spec_{name}.md").read_text()
            for name in ["prose", "table", "wave"])
    else:
        spec = (pdir / f"spec_{fmt}.md").read_text()
    user = (f"# Specification\n\n{spec}\n\n# Language requirements\n\n{dialect_txt}\n"
            f"# Module header (use verbatim)\n\n```{lang}\n{header}```\n\n"
            f"Write the complete module now.")
    return system, user


def call_mock(system, user, model, temperature, seed, problem):
    """'mock-ref' -> reference; 'mock-mutant' -> random mutant; 'mock-mixed' -> reference 60% of the time."""
    pdir = ROOT / "problems" / problem
    rng = random.Random(seed)
    muts = sorted((pdir / "mutants").glob("*.sv"))
    if model == "mock-ref" or (model == "mock-mixed" and rng.random() < 0.6) or not muts:
        code = (pdir / "ref.sv").read_text()
    else:
        code = rng.choice(muts).read_text()
    return {"text": f"Here is the design:\n\n```systemverilog\n{code}```\n",
            "usage": {"input_tokens": len(system + user) // 4, "output_tokens": len(code) // 4},
            "model_version": model}


def call_openai(system, user, model, temperature, seed, max_tokens):
    """Any OpenAI-compatible chat endpoint (OpenAI, OpenRouter, Together, a local server, ...).

    Environment (.env):
      OPENAI_API_KEY          key for the endpoint
      OPENAI_BASE_URL         e.g. https://openrouter.ai/api/v1 (unset = api.openai.com)
      OPENAI_PROVIDER_ORDER   OpenRouter only: comma-separated hosts, e.g. "deepinfra/bf16". Requests go
                              to these hosts only (no fallback), so every sample of a run comes from the
                              same deployment and quantisation of an open-weight model.
      OPENAI_REASONING_EFFORT optional low|medium|high for reasoning models (unset = endpoint default)

    The response is streamed (long reasoning runs outlive a plain request) and retried on connection,
    rate-limit and server errors. The host that served the request and the reasoning-token count are
    recorded with the sample."""
    import openai
    client = openai.OpenAI(base_url=os.environ.get("OPENAI_BASE_URL") or None, timeout=1800, max_retries=0)
    kw = dict(model=model, temperature=temperature, max_tokens=max_tokens, stream=True,
              stream_options={"include_usage": True},
              messages=[{"role": "system", "content": system}, {"role": "user", "content": user}])
    if seed is not None:
        kw["seed"] = seed
    if os.environ.get("OPENAI_REASONING_EFFORT"):
        kw["reasoning_effort"] = os.environ["OPENAI_REASONING_EFFORT"]
    order = [h.strip() for h in os.environ.get("OPENAI_PROVIDER_ORDER", "").split(",") if h.strip()]
    if order:
        kw["extra_body"] = {"provider": {"order": order, "allow_fallbacks": False}}

    def once():
        text, reasoning_chars, usage, finish, version, fp, host = [], 0, None, None, None, None, None
        for ch in client.chat.completions.create(**kw):
            extra = ch.model_extra or {}
            if extra.get("error"):                      # OpenRouter reports mid-stream failures in-band
                raise openai.APIConnectionError(message=str(extra["error"])[:200], request=None)
            version, host = ch.model or version, extra.get("provider") or host
            fp = getattr(ch, "system_fingerprint", None) or fp
            if ch.usage:
                usage = ch.usage
            for c in ch.choices or []:
                d = c.delta
                if d is not None:
                    text.append(d.content or "")
                    dx = d.model_extra or {}
                    reasoning_chars += len(dx.get("reasoning") or dx.get("reasoning_content") or "")
                finish = c.finish_reason or finish
        if finish is None:
            raise openai.APIConnectionError(message="stream ended without a finish reason", request=None)
        u = {"input_tokens": getattr(usage, "prompt_tokens", None),
             "output_tokens": getattr(usage, "completion_tokens", None)}
        det = getattr(usage, "completion_tokens_details", None)
        if det is not None and getattr(det, "reasoning_tokens", None) is not None:
            u["reasoning_tokens"] = det.reasoning_tokens
        cost = (getattr(usage, "model_extra", None) or {}).get("cost")
        if cost is not None:
            u["cost_usd"] = cost
        return {"text": "".join(text), "usage": u, "model_version": version, "system_fingerprint": fp,
                "stop_reason": finish, "host": host, "reasoning_chars": reasoning_chars,
                "reasoning_effort": kw.get("reasoning_effort")}

    for attempt in range(6):
        try:
            return once()
        except (openai.APIConnectionError, openai.InternalServerError, openai.RateLimitError,
                openai.APITimeoutError) as e:
            if attempt == 5:
                raise
            print(f"   API retry {attempt + 1}: {str(e)[:80]}", flush=True)
            time.sleep(10 * (attempt + 1))


def load_dotenv(path=ROOT / ".env"):
    """Minimal .env reader (KEY=value lines); real environment variables win."""
    if not path.exists():
        return
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip().removeprefix("export ").strip(), v.strip().strip("'\""))


def call_anthropic(system, user, model, temperature, seed, max_tokens):
    """Plain single-turn request. No refusal fallback is configured on purpose: a fallback would
    silently answer with a different model and contaminate the cell; a refusal is scored as no code.

    Current Claude models reject non-default sampling parameters (HTTP 400) and the current SDK no
    longer has the argument. When that happens the
    request is re-sent without `temperature` and the record gets temperature=None ("API default"),
    so the n samples of a cell are independent draws at the provider's default sampling."""
    import anthropic
    client = anthropic.Anthropic()
    kw = dict(model=model, max_tokens=max_tokens, system=system, messages=[{"role": "user", "content": user}])
    used = temperature

    def send(**extra):
        # streamed, so a long generation is not dropped as an idle connection; a dropped connection
        # is retried (the request is re-sent from scratch, nothing partial is kept)
        for attempt in range(5):
            try:
                with client.messages.stream(**extra, **kw) as s:
                    return s.get_final_message()
            except (anthropic.APIConnectionError, anthropic.InternalServerError, anthropic.RateLimitError) as e:
                if attempt == 4:
                    raise
                print(f"   API retry {attempt + 1}: {str(e)[:80]}", flush=True)
                time.sleep(5 * (attempt + 1))

    try:
        r = send(temperature=temperature)
    except (anthropic.BadRequestError, TypeError) as e:   # TypeError: SDK >= 2 has no such argument
        if "temperature" not in str(e).lower():
            raise
        used = None
        r = send()
    return {"text": "".join(b.text for b in r.content if b.type == "text"),
            "usage": {"input_tokens": r.usage.input_tokens, "output_tokens": r.usage.output_tokens},
            "model_version": r.model, "stop_reason": r.stop_reason, "temperature_used": used}


def generate(problem, fmt, dialect, provider, model, n, temperature, max_tokens, run_id, seed0=0,
             greedy_extra=False):
    """n samples at `temperature`; if greedy_extra, one more sample at T=0 (flagged greedy=True,
    excluded from pass@k by score.py, used for determinism checks)."""
    load_dotenv()
    system, user = build_prompt(problem, fmt, dialect)
    out_dir = ROOT / "runs" / run_id
    out_dir.mkdir(parents=True, exist_ok=True)
    jsonl = out_dir / "generations.jsonl"
    prompt_hash = hashlib.sha256((system + user).encode()).hexdigest()[:12]
    (out_dir / "prompts").mkdir(exist_ok=True)
    (out_dir / "prompts" / f"{problem}__{fmt}__{dialect}__{prompt_hash}.md").write_text(
        f"<!-- SYSTEM -->\n{system}\n<!-- USER -->\n{user}")
    plan = [(i, temperature, False) for i in range(n)]
    if greedy_extra:
        plan.append((n, 0.0, True))
    records = []
    for i, temp, greedy in plan:
        seed = seed0 + i
        t0 = time.time()
        if provider == "mock":
            resp = call_mock(system, user, model, temp, seed, problem)
        elif provider == "openai":
            resp = call_openai(system, user, model, temp, seed, max_tokens)
        elif provider == "anthropic":
            resp = call_anthropic(system, user, model, temp, seed, max_tokens)
        else:
            raise ValueError(provider)
        rec = {"gen_id": str(uuid.uuid4())[:8], "run_id": run_id, "problem": problem, "format": fmt,
               "dialect": dialect, "provider": provider, "model": model,
               "model_version": resp.get("model_version"), "sample": i, "seed": seed, "greedy": greedy,
               "temperature": resp.get("temperature_used", temp), "max_tokens": max_tokens, "prompt_hash": prompt_hash,
               "usage": resp["usage"], "stop_reason": resp.get("stop_reason"),
               "host": resp.get("host"), "system_fingerprint": resp.get("system_fingerprint"),
               "reasoning_effort": resp.get("reasoning_effort"), "reasoning_chars": resp.get("reasoning_chars"),
               "latency_s": round(time.time() - t0, 2),
               "timestamp": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
               "response": resp["text"]}
        with open(jsonl, "a") as f:
            f.write(json.dumps(rec) + "\n")
        records.append(rec)
    return records


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--problem", required=True)
    ap.add_argument("--format", required=True, choices=FORMATS)
    ap.add_argument("--dialect", default="sv", choices=list(DIALECTS))
    ap.add_argument("--provider", default="mock", choices=["mock", "openai", "anthropic"])
    ap.add_argument("--model", default="mock-mixed")
    ap.add_argument("--n", type=int, default=1)
    ap.add_argument("--temperature", type=float, default=0.8)
    ap.add_argument("--max-tokens", type=int, default=4096)
    ap.add_argument("--run-id", default="dev")
    ap.add_argument("--seed0", type=int, default=0)
    ap.add_argument("--greedy-extra", action="store_true")
    ap.add_argument("--print-prompt", action="store_true")
    a = ap.parse_args()
    if a.print_prompt:
        s, u = build_prompt(a.problem, a.format, a.dialect)
        print("=== SYSTEM ===\n" + s + "\n=== USER ===\n" + u)
    else:
        recs = generate(a.problem, a.format, a.dialect, a.provider, a.model, a.n,
                        a.temperature, a.max_tokens, a.run_id, a.seed0, a.greedy_extra)
        print(f"{len(recs)} generations appended to runs/{a.run_id}/generations.jsonl")
