# Reproducing the results

Project 11, UCLA ECE M202A Fall 2026. This file takes you from a fresh clone to the numbers on the
[project website](https://lukesummers-20.github.io/202a-proj/).

There are two levels:

- **Without any API key (recommended).** Every model response, extracted design and grading outcome is stored in
  `runs/`. Everything downstream of generation (grading, rescoring, statistics, failure labels, figures) can be
  re-run locally in a few minutes and reproduces the reported numbers exactly.
- **With paid API access.** The samples themselves can be regenerated. Sampling is not deterministic, so a
  regenerated matrix gives different individual designs and slightly different pass counts.

Nothing here needs special hardware. All results are from RTL simulation; no physical device or synthesis is
involved.

## 1. Tested environment

| Component | Version tested |
|---|---|
| OS | macOS 27.0 on Apple silicon (arm64) |
| Icarus Verilog | 13.0 |
| Verilator | 5.054 |
| Python | 3.12.13 (in a virtual environment) |
| cocotb | 2.1.0 |
| pyslang | 12.1.0 |
| numpy / matplotlib | 2.5.4 / 3.11.2 |
| PyYAML | 6.0.3 |
| anthropic / openai (only for regeneration) | 2.4.0 / 3.42.1 |

Not tested on Linux or Windows. The scripts are plain Python and the simulators are available on Linux, so it
should work there, but `tools/demo.sh` assumes `zsh` and the Makefile assumes `python3.12` is on the path.

## 2. Install

```bash
git clone https://github.com/lukesummers-20/202a-proj.git
cd 202a-proj
brew install icarus-verilog verilator python@3.12
make setup        # creates .venv and installs requirements.txt
make tools        # prints: Icarus version, Verilator version, cocotb version
```

`requirements.txt` is unpinned; the versions in the table above are the ones the results were produced with.
Python 3.12 is required because the cocotb and pyslang wheels used here target it.

## 3. Smoke test (under a minute)

```bash
.venv/bin/python scripts/simulate.py --problem sync_fifo --design problems/sync_fifo/ref.sv --sim verilator
# expected: {"status": "pass", "sim": "verilator", ...}                                        about 2 s

tools/demo.sh
# expected: a design written by Sonnet from the prose spec FAILS ("device address (write) not acknowledged"),
# the same design with one constant changed PASSES, then counts of the error per format: 9, 2, 0, 1.
# about 6 s. The saved output of this script is docs/demo_output.txt.
```

If both work, the toolchain is set up correctly.

## 4. Reproduce without an API key

Run these from the repository root, in this order. Runtimes were measured on the machine above.

| # | Command | What it does | Output | Runtime |
|---|---|---|---|---|
| 1 | `make check` | For every problem: reference passes, every mutant fails, headers match, prompts build, reference lints | `runs/checks/<id>/summary.json`; prints a kill rate per problem | 76 s |
| 2 | `make audit` | Cross-problem testbench-strength table on both simulators | `runs/audit/audit.md`, `audit.json`; last line `7/7 problems OK, 55/55 mutants killed on icarus + verilator` | 73 s |
| 3 | `.venv/bin/python scripts/rescore.py --problem i2c_master --runs 'haiku_fmt_i2c_master_*' 'haiku_fmt2_i2c_master_*' 'sonnet_fmt_i2c_master_*' --rename-iff` | Re-simulates the 160 stored `i2c_master` designs against the current (relaxed) testbench, and the keyword-rename sensitivity score | `runs/<run>/results_rescored.jsonl` | about 3 min (estimated from 11 s for one run directory of 10 designs; not timed in full) |
| 4 | `.venv/bin/python scripts/rescore_lastblock.py --runs pilot 'haiku_fmt_*' 'haiku_fmt2_*' 'sonnet_fmt_*' 'sonnet_fmt2_*' 'gptoss_fmt_*' 'gptoss_hard_*'` | Finds responses whose first and last code block differ (3 of them) and grades the last block | `runs/<run>/lastblock.jsonl` | under 1 min |
| 5 | `.venv/bin/python scripts/collect.py` | Merges all final runs into one table | `runs/final/all_results.jsonl` (1,420 rows), `runs/final/summary.csv` | under 1 s |
| 6 | `.venv/bin/python scripts/contrasts.py` | Format contrasts paired by problem (bootstrap, permutation test, Holm), Fisher tests per cell | `runs/final/contrasts.csv`; prints the tables | 2 s |
| 7 | `.venv/bin/python tools/merge_failure_labels.py` | Merges per-failure cause labels and checks them against the results table | `runs/final/failure_labels.jsonl`, `failure_summary.csv` | under 1 s |
| 8 | `.venv/bin/python scripts/figures.py` | Draws the four figures | `docs/figures/fig_*.png`, `.svg` | 1 s |

Steps 3 and 4 can be skipped: their outputs are already stored in the repository, and steps 5 to 8 read them.
Steps 5 to 8 were re-run from the stored data as a check and reproduced `summary.csv`, `contrasts.csv` and
`failure_labels.jsonl` byte for byte. `contrasts.py` uses a fixed random seed.

Expected headline output of step 5 (passes / samples per format: prose, table, waveform, combined):

```
claude-haiku-5-5  [hard]   ALL    95/120   88/120   96/120  102/120
claude-sonnet-5-5 [hard]   ALL     49/60    58/60    58/60    59/60
openai/gpt-oss-120b [easy] ALL     59/90    60/90    54/90    57/90
openai/gpt-oss-120b [hard] ALL      4/40     3/40     0/40     4/40
```

### Grade a single stored design

```bash
.venv/bin/python scripts/simulate.py --problem <problem> --design <path/to/design.sv> --sim verilator --timeout 300
```

Stored designs are under `runs/<run>/designs/<cell>/`. The patched copies that confirmed each failure's cause
are under `evidence/failure_analysis/`.

### Which script produces which reported result

| Result on the website | Script | Input | Output |
|---|---|---|---|
| Testbench audit (7/7 problems, 55/55 mutants) | `scripts/audit.py` (`make audit`) | `problems/` | `runs/audit/audit.md` |
| Pass counts per cell and per format (Figure 1, Figure 2, pooled table) | `scripts/collect.py`, `scripts/figures.py` | `runs/pilot`, `runs/haiku_fmt*`, `runs/sonnet_fmt*`, `runs/gptoss_fmt_*`, `runs/gptoss_hard_*` | `runs/final/summary.csv`, `docs/figures/fig_passrate_heatmap.*`, `fig_format_pooled.*` |
| Format contrasts and p-values | `scripts/contrasts.py` | `runs/final/all_results.jsonl` | `runs/final/contrasts.csv` |
| Sonnet halved-address count (9, 2, 0, 1 of 30) | `tools/demo.sh` step 5 (a `grep` over stored designs) | `runs/sonnet_fmt_i2c_slave_*`, `runs/sonnet_fmt2_i2c_slave_*` | printed; `docs/demo_output.txt` |
| Format-linked errors (Figure 3) | `scripts/figures.py` | `runs/final/format_linked_causes.json` (hand-entered from the labels and the evidence folder) | `docs/figures/fig_format_linked.*` |
| Failure causes (Figure 4) and verdict counts | `tools/merge_failure_labels.py`, `scripts/figures.py` | `evidence/failure_analysis/*/labels.jsonl` plus the first-pass labels inside the merge script | `runs/final/failure_labels.jsonl`, `failure_summary.csv`, `docs/figures/fig_failure_causes.*` |
| Relaxed-testbench and keyword-rename scores | `scripts/rescore.py` | stored `i2c_master` designs | `results_rescored.jsonl` per run; column `pass_with_iff_rename` in `summary.csv` |
| Last-block against first-block score | `scripts/rescore_lastblock.py` | stored responses | `lastblock.jsonl` per run; column `pass_first_block` in `summary.csv` |
| Pilot results (ceiling, dialect) | `make report RUN=pilot` | `runs/pilot` | `runs/pilot/summary.csv`; write-up in `checkpoint2/checkpoint2.md` |

What cannot be recomputed mechanically: the cause labels themselves. Each was assigned by reading a design,
patching it and re-simulating; the patched designs and scripts are kept in `evidence/failure_analysis/`, but the
scripts there contain absolute paths from the original working directory and are a record, not runnable tools.

## 5. Regenerate samples (needs paid API access)

### Credentials

Put keys in a file named `.env` in the repository root. It is git-ignored and no secret is committed.

```
ANTHROPIC_API_KEY=...                        # Claude models
OPENAI_API_KEY=...                           # an OpenRouter key, for gpt-oss-120b
OPENAI_BASE_URL=https://openrouter.ai/api/v1
OPENAI_PROVIDER_ORDER=deepinfra/bf16         # pin one host and quantisation; no fallback
```

On OpenRouter the account's privacy settings must allow the pinned host, otherwise requests fail with a
"no endpoints found" error.

### Commands as used

Each cell (one problem, one format) was run under its own run id so that cells could run in parallel. `<p>` is a
problem and `<f>` one of `prose table wave combined`.

```bash
# Pilot: easy set, three Claude models, n = 5 (repeat for each model id)
make pilot PROVIDER=anthropic MODEL=claude-haiku-5-5          # also claude-sonnet-5-5, claude-opus-5-5

# Haiku 5.5, hard set: n = 10, then a top-up of n = 20 (30 per cell in total)
.venv/bin/python scripts/run_matrix.py --run-id haiku_fmt_<p>_<f>  --problems <p> --formats <f> --dialects sv \
    --provider anthropic --model claude-haiku-5-5 --n 10 --max-tokens 64000 --sim both --sim-timeout 300
.venv/bin/python scripts/run_matrix.py --run-id haiku_fmt2_<p>_<f> --problems <p> --formats <f> --dialects sv \
    --provider anthropic --model claude-haiku-5-5 --n 20 --max-tokens 64000 --sim both --sim-timeout 300

# Sonnet 5.5, hard set: n = 10; i2c_slave topped up with four chunks of 5 (seed0 = 10, 15, 20, 25)
.venv/bin/python scripts/run_matrix.py --run-id sonnet_fmt_<p>_<f> --problems <p> --formats <f> --dialects sv \
    --provider anthropic --model claude-sonnet-5-5 --n 10 --max-tokens 64000 --sim both --sim-timeout 300
.venv/bin/python scripts/run_matrix.py --run-id sonnet_fmt2_i2c_slave_<f>_c<k> --problems i2c_slave --formats <f> \
    --dialects sv --provider anthropic --model claude-sonnet-5-5 --n 5 --seed0 <10+5k> --max-tokens 64000 \
    --sim both --sim-timeout 900

# gpt-oss-120b: the whole matrix (easy set 3 chunks of 10 per cell, hard set 2 chunks of 5 per cell)
runs/gptoss_logs/launch_matrix.sh
#   which runs, per chunk:
#   scripts/run_matrix.py --run-id gptoss_fmt_<p>_<f>_c<k> --problems <p> --formats <f> --dialects sv \
#       --provider openai --model openai/gpt-oss-120b --n 10 --seed0 <10k> --temperature 1.0 \
#       --max-tokens 32000 --sim both --sim-timeout 900
```

`launch_matrix.sh` contains an absolute path to the original checkout on its first `cd` line; edit that line
before running it elsewhere. A new run must use a new run id (or an empty run directory), because results are
appended.

Notes on sampling:

- The Claude models do not accept a temperature setting; `--temperature` is ignored for them and the samples are
  independent draws at the API default. The seed is recorded but has no effect there.
- gpt-oss-120b runs at temperature 1.0 with seed = `seed0` + sample index. The host does not guarantee identical
  output for an identical seed.
- `--max-tokens` must be large: Haiku 5.5 spends 13,000 to 48,000 output tokens per hard-set sample, mostly
  reasoning. With the runner's default of 4,096 the responses come back empty.

### Cost and time of the stored runs

| Runs | Samples | API cost | Wall time per sample (median) |
|---|---|---|---|
| Pilot (three Claude models, easy set, both dialects) | 270 | about $3 | about 6 s |
| Haiku 5.5, hard set | 480 | about $5 | about 80 s |
| Sonnet 5.5, hard set | 240 | about $30 | about 60 s |
| gpt-oss-120b, easy and hard sets | 520 | under $0.50 | 50 s (easy), about 200 s (hard) |

Simulation adds a few seconds per design and runs locally. After regenerating, repeat section 4 from step 3.
Note that `collect.py` reads fixed run-id patterns (`pilot`, `haiku_fmt_*`, `haiku_fmt2_*`, `sonnet_fmt_*`,
`sonnet_fmt2_*`, `gptoss_fmt_*`, `gptoss_hard_*`), so regenerated runs must use those names to be picked up, and
the failure labels will no longer match the new designs.

## 6. Data in this repository

| Location | Content | Kind |
|---|---|---|
| `problems/` | Specifications, references, testbenches, mutants | inputs (hand-written; four references adapted from OpenCores) |
| `runs/<run>/generations.jsonl` | Every raw model response with prompt hash, model version, token usage, seed, stop reason | raw model output |
| `runs/<run>/prompts/` | The exact prompt of each cell | inputs |
| `runs/<run>/designs/` | The code extracted from each response | processed |
| `runs/<run>/results.jsonl` | Lint and per-simulator outcome of each design at the time of the run | generated results |
| `runs/<run>/results_rescored.jsonl`, `lastblock.jsonl` | Outcomes under the final scoring rules | generated results |
| `runs/final/` | The reported tables | generated results |
| `evidence/failure_analysis/` | Patched designs and labels behind the failure analysis | analysis record |

Pass and fail are outcomes of RTL simulation with a cocotb testbench; there are no physical measurements and no
units beyond counts, clock cycles in assertion messages, and token counts. About 40 MB of data is committed;
simulator build directories (`runs/**/sim_*`) are git-ignored and are recreated when a design is re-simulated.

Screening runs (`runs/*_screen*`, `runs/fmt_screen_*`, `runs/cvdp_screen*`, `runs/rtllm_screen`) are kept for the
record and are not part of the reported table.

## 7. Known issues

- **Icarus Verilog rejects some legal SystemVerilog** (for example assigning an enum from a conditional
  expression: "This assignment requires an explicit cast"). 132 designs that pass on Verilator do not compile on
  Icarus. The score follows Verilator; both outcomes are stored in `sim_by_tool`.
- **Two gpt-oss `sync_fifo` designs pass on Verilator and fail on Icarus**, because a combinational block reads a
  flag before assigning it. They are counted as passes under the Verilator-first rule.
- **The lint step does not detect multiple-driver errors**, because it does not run Slang's analysis pass.
  Verilator rejects such designs at compile time, so scores are unaffected.
- **`make waves`** replays timing diagrams against a reference only for `sync_fifo`; for the other problems it
  reports the diagrams as skipped.
- **The difficulty screens are not reproducible from this repository alone.** `scripts/rtllm_screen.py` and
  `scripts/cvdp_screen.py` need the RTLLM repository cloned to `external/rtllm` and the CVDP dataset file placed in
  `external/cvdp/`; neither is redistributed here. They are not needed for any reported result.
- **Regeneration depends on hosted models** that can change or be withdrawn. The gpt-oss-120b weights are a fixed
  public release; the Claude model ids are the ones recorded in each `generations.jsonl` row.
- Linux and Windows are untested.
