# Project 11: Does the form of a hardware spec change how well LLMs write RTL?

UCLA ECE M202A, Fall 2026 · Luke Summers (solo project)

- **Project website (final report):** https://lukesummers-20.github.io/202a-proj/
- **Repository:** https://github.com/lukesummers-20/202a-proj
- **Reproduce the results:** [REPRODUCING.md](REPRODUCING.md)
- **Contributions:** [CONTRIBUTIONS.md](CONTRIBUTIONS.md)
- **Slides:** [docs/slides/](docs/slides/) (final presentation and midterm checkpoint, PDF and PowerPoint)

## The problem

Small digital blocks (serial receivers, FIFOs, bus interfaces) are documented in datasheets as a mix of prose,
register tables and timing diagrams. When a language model is asked to write the RTL for such a block, the prompt
is usually prose. This project measures whether that matters. Each of seven designs is specified four ways:
**prose**, **table**, **WaveDrom waveform** (as text), and all three **combined**. Four models write
SystemVerilog from each form, and every result is graded in simulation by the same audited testbench, so the
specification format is the only thing that changes.

## Main findings

From 1,420 graded designs (full account on the website; numbers in `runs/final/`):

1. **No format is better in general.** For the cells that are not at ceiling or floor, pass rates per format are
   within sampling noise: Haiku 5.5 on the hard set 73% (table) to 85% (combined); gpt-oss-120b on the easy set
   60% to 67%. Combined was never significantly worse than a single format.
2. **One misreading gives the only significant effect.** Sonnet 5.5 on `i2c_slave` passes 21/30 from prose and
   28–29/30 from the other formats. In 9 of 30 prose designs it halves the device address (`0x1E` for `0x3C`);
   in 0 of 30 waveform designs, where the diagram shows the byte on the wire (Fisher exact p ≈ 0.002). Pooled over
   the hard set, prose is 12 points below combined for Sonnet (Holm-adjusted p = 0.016 with the last code block
   scored; 0.13 with the first block scored, see limitations). The address count does not depend on scoring.
3. **Each format has characteristic errors** (exploratory): prose loses single facts stated mid-paragraph; a
   table that gives an expression gets copied correctly; register layouts drawn as bit-field diagrams were
   transcribed in reversed bit order.
4. **Most failures are unrelated to the specification**: coding slips such as an edge detector written backwards,
   `casez` with `x` as the wildcard, a SystemVerilog keyword used as a signal name, or one variable driven from
   two processes. All 395 failures have a labelled cause; 323 were confirmed by patching and re-simulating.
5. **Model strength dominates.** On the hard set Sonnet passes 224/240, Haiku 381/480, gpt-oss 11/160.

## What is implemented and tested

- **Seven problems**, each with three specification formats, a reference design, a cocotb testbench and
  mutants (55 in total). `make check` and `make audit` pass: every reference passes and every mutant fails on both
  Icarus Verilog and Verilator.
- **The pipeline** from prompt to score, for the Anthropic API and for any OpenAI-compatible endpoint, including
  designs with several modules.
- **All generations are stored** (prompts, raw responses, extracted designs, per-simulator outcomes), so
  everything after generation can be re-run without an API key.
- **Analysis**: rescoring of stored designs, a merged results table with Wilson intervals, format contrasts
  paired by problem, per-failure cause labels with patched designs as evidence, and the figures.

### Important limitations

- Only a few cells are informative: the Claude models are at ceiling on the easy set, gpt-oss-120b is at the floor
  on the hard set, and Opus 5.5 was only screened on the hard set.
- Seven problems; the hard set is all protocol state machines. One prompt wording and one specification author.
- Three scoring rules were fixed after seeing data (one testbench relaxed, last code block scored, a keyword
  rename reported as a sensitivity score). Original outcomes are stored next to the rescored ones.
- Four of the five format-linked error patterns were found by inspecting failures, not predicted.
- Simulation only (no synthesis). Verilator decides the score for SystemVerilog; 132 passing designs do not
  compile on Icarus, and two gpt-oss passes are simulator-dependent.
- Automatic replay of waveform diagrams against the reference covers `sync_fifo` only.

The website lists these in full.

## Pipeline

```
problems/<id>/spec_{prose,table,wave}.md ─┐
prompts/system.txt | system_multi.txt       ├─► generate.py ─► runs/<run>/generations.jsonl  (every raw response)
prompts/dialect_{sv,v2001}.txt              │        │           providers: anthropic | openai-compatible | mock
problems/<id>/header.{sv,v} ───────────────┘        │
                                               extract.py   fenced code block with the module(s)
                                                     │
                              lint.py   Slang parse/elaborate · Verilator --lint-only · port check · dialect check
                                                     │
                           simulate.py  compile (Icarus -g2012 | Verilator), then the cocotb testbench
                                        (identical for every format), hard wall-clock limit
                                                     │
                            run_matrix.py ─► runs/<run>/results.jsonl  (one row per generation)
                                                     │
              rescore.py · rescore_lastblock.py      re-simulate stored designs against the current testbench
                                                     │
     collect.py ─► runs/final/all_results.jsonl, summary.csv        contrasts.py ─► runs/final/contrasts.csv
     tools/merge_failure_labels.py ─► runs/final/failure_labels.jsonl, failure_summary.csv
     figures.py ─► docs/figures/*.png, *.svg
```

## Quick start (macOS)

```bash
brew install icarus-verilog verilator
make setup            # python3.12 venv with cocotb, pyslang, pyyaml, openai, anthropic, matplotlib, numpy
make tools            # prints tool versions
tools/demo.sh         # 6-second walkthrough: grade one real failing design and its one-constant fix
```

Tested with Icarus Verilog 13.0, Verilator 5.054, Python 3.12, cocotb 2.1.0, pyslang 12.1.0 on macOS (Apple
silicon). Full instructions, expected outputs and runtimes are in [REPRODUCING.md](REPRODUCING.md).

## Where everything lives

| Folder | Purpose | Entry points |
|---|---|---|
| `problems/<id>/` | One problem: `problem.yaml` (ports, hidden requirements, provenance), `header.sv`/`header.v`, `spec_prose.md`, `spec_table.md`, `spec_wave.md`, `ref.v`/`ref.sv` (never shown to the model), `tb/test_<id>.py`, `mutants/` | `scripts/check_problem.py <id>` |
| `prompts/` | Fixed zero-shot prompt parts: `system.txt`, `system_multi.txt` (multi-module problems), dialect instructions | `make prompt` |
| `scripts/` | The pipeline and analysis | `run_matrix.py` (generate + grade a matrix), `simulate.py` (grade one design), `audit.py`, `rescore.py`, `rescore_lastblock.py`, `collect.py`, `contrasts.py`, `figures.py`; `score.py`, `heatmap.py`, `labels.py` (pilot reporting); `cvdp_screen.py`, `rtllm_screen.py` (difficulty screens) |
| `tools/` | `demo.sh` (presentation walkthrough), `merge_failure_labels.py`, `wavegen/` (generators for three waveform specs), `slides/` (`build.sh` rebuilds the final deck and speaker script), `site/` (`build_site.py` fills `docs/index.html` from `runs/final/`) | `tools/demo.sh` |
| `runs/<run_id>/` | Stored experiments: `generations.jsonl`, `prompts/`, `designs/`, `results.jsonl`, and where applicable `results_rescored.jsonl`, `lastblock.jsonl` | see run list in REPRODUCING.md |
| `runs/final/` | **Reported results**: `all_results.jsonl`, `summary.csv`, `contrasts.csv`, `failure_labels.jsonl`, `failure_summary.csv`, `format_linked_causes.json` | `scripts/collect.py` |
| `runs/audit/`, `runs/checks/` | Testbench-strength evidence | `make audit`, `make check` |
| `evidence/failure_analysis/` | Failing designs, the patched copies that confirmed each root cause, bulk-patch scripts, per-pass labels | its `README.md` |
| `docs/` | Project website (`index.html`), `figures/`, `slides/`, `demo_output.txt` | GitHub Pages serves this folder |
| `checkpoint2/` | Midterm checkpoint: pilot write-up, scope lock (with an "As executed" section), audit table | `scope_lock.md` |
| `feasibility/` | Checkpoint 1 write-up | |
| `external/` | `cvdp_candidates/` (parked screening problems); `cvdp/` and `rtllm/` hold third-party benchmark data that is not committed | |

## Problems

| Set | Problem | Design | Reference |
|---|---|---|---|
| easy | `prio_enc8` | 8-to-3 priority encoder | written for this project |
| easy | `sync_fifo` | synchronous FIFO, depth 4 | written for this project |
| easy | `spi_slave_rx` | SPI mode-0 byte receiver | written for this project |
| hard | `i2c_slave` | I2C slave with an 8-register map and glitch filter | OpenCores `i2cSlave` |
| hard | `spi_master` | SPI master with two FIFOs, 4 modes, clock divider, interrupt | OpenCores `simple_spi` |
| hard | `uart_fifo` | UART with FIFOs and CTS/RTS flow control | OpenCores `sasc` |
| hard | `i2c_master` | I2C master with prescaler, clock stretching, arbitration | OpenCores `i2c` (master-only revision) |

## Credits and licences

Reused components, distinguished from this project's own work:

- **Reference RTL (hard set)** is taken from OpenCores and used unchanged except for removing `` `include `` lines
  and simulation-only `#1` delays, and adding a wrapper with this project's port names. The original notices are
  preserved at the top of each `problems/<id>/ref.v`.
  - `i2c_slave`: `i2cSlave` by Steve Fielding, LGPL 2.1 (github.com/freecores/i2cslave @ ffe84e9)
  - `spi_master`: `simple_spi` by Richard Herveille, FIFO by Rudolf Usselmann and Richard Herveille, permissive
    notice in the file headers (github.com/freecores/simple_spi @ 61c39a5)
  - `uart_fifo`: `sasc` by Rudolf Usselmann, permissive notice in the file headers (github.com/freecores/sasc @ af5b8ec)
  - `i2c_master`: `i2c` master core by Richard Herveille, permissive notice in the file headers (master-only
    revision as shipped in github.com/freecores/i2cslave @ ffe84e9, `model/`)
- **Tools:** Icarus Verilog, Verilator, cocotb, Slang (pyslang), WaveDrom's JSON format, matplotlib.
- **Models:** Claude Haiku 5.5, Sonnet 5.5 and Opus 5.5 (Anthropic API); gpt-oss-120b (open weights, Apache 2.0)
  through OpenRouter, pinned to DeepInfra's unquantised deployment.
- **Screening only, not in the results:** RTLLM v2.1 (MIT) and NVIDIA CVDP v1.1.0 (non-code content CC BY 4.0,
  code Apache 2.0). Neither dataset is redistributed here.

Everything else (specifications, testbenches, mutants, the easy-set references, scripts, analysis) was written for
this project.

## Adding a problem

Copy `problems/spi_slave_rx/` to `problems/<new_id>/`; replace `problem.yaml`, the headers, the three
specifications, the reference and the testbench (`tb/test_<new_id>.py`); write mutants that each contain one
realistic bug; then run `python scripts/check_problem.py <new_id> --sims icarus verilator` until every check
passes. Set `multi_module: true` in `problem.yaml` if a solution may use helper modules. Read each specification
format alone and confirm the reference follows from it; that check is manual.
