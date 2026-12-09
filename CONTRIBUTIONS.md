# Contributions

Project 11, UCLA ECE M202A Fall 2026: *Does the form of a hardware spec change how well LLMs write RTL?*

## Team

This is a one-person project. **Luke Summers** is the only team member and is responsible for all of the work
listed below, for the decisions behind it and for the conclusions drawn from it.

## Outputs by area

| Area | Concrete outputs | Where |
|---|---|---|
| Question and scope | Research question, success criteria, the mid-quarter change of scope (dropping the CVDP/RTLLM problem set after the difficulty screens, adding OpenCores-derived cores and an open-weight model) | `checkpoint2/scope_lock.md`, website section 3 |
| Problem set and specifications | Seven problems; prose, table and waveform specifications for each (21 documents); module headers and pin conventions; generator scripts for three waveform specifications | `problems/`, `tools/wavegen/` |
| References | References for `prio_enc8`, `sync_fifo`, `spi_slave_rx`; selection, adaptation and wrapping of four OpenCores cores (third-party RTL, credited in the README) | `problems/*/ref.*` |
| Testbenches and audit | Seven cocotb testbenches; 55 mutants; the acceptance check and the cross-simulator audit | `problems/*/tb`, `problems/*/mutants`, `scripts/check_problem.py`, `scripts/audit.py`, `runs/audit/` |
| Pipeline | Generation for the Anthropic API and OpenAI-compatible endpoints (streaming, retries, host pinning), multi-module support, extraction, lint, isolated simulation, matrix runner, scoring | `scripts/`, `prompts/` |
| Difficulty screening | Screens of CVDP, RTLLM v2.1 and candidate OpenCores cores that led to the final problem set | `scripts/cvdp_screen.py`, `scripts/rtllm_screen.py`, `runs/*_screen*`, `checkpoint2/external_problems.md` |
| Experiments | 1,420 graded generations in the final table: pilot (three Claude models), Haiku 5.5 and Sonnet 5.5 on the hard set, gpt-oss-120b on both sets; choice of sample sizes and top-ups | `runs/` |
| Scoring decisions | Testbench relaxation for `i2c_master`, last-code-block scoring, the keyword-rename sensitivity score; each stored next to the original outcome | `scripts/rescore.py`, `scripts/rescore_lastblock.py` |
| Failure analysis | Cause, category and verdict for 395 failing designs; 323 confirmed by patch and re-simulation; patched designs kept as evidence | `runs/final/failure_labels.jsonl`, `evidence/failure_analysis/` |
| Statistics | Wilson intervals, format contrasts paired by problem (bootstrap, permutation test, Holm correction), Fisher tests | `scripts/collect.py`, `scripts/contrasts.py`, `runs/final/` |
| Reporting | Figures, website, slides, demonstration script, reproduction guide | `scripts/figures.py`, `docs/`, `tools/demo.sh`, `REPRODUCING.md` |


## Third-party work

The four hard-set reference designs come from OpenCores (Steve Fielding; Richard Herveille; Rudolf Usselmann).
Simulators, the test framework, the linter and the benchmark datasets used for screening are also third-party.
All are credited, with licences, in the [README](README.md#credits-and-licences).
