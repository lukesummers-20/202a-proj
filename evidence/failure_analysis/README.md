# Failure-analysis evidence

Working files behind `runs/final/failure_labels.jsonl`: copies of failing designs, the patched copies used to
confirm each root cause by re-simulation, the scripts that applied patches in bulk, and each pass's own labels.
Copied from the analysis scratch directories on 2026-12-08; simulator build output was left out.

| directory | covers |
|---|---|
| `pilot/` | the one pilot failure (Haiku, `spi_slave_rx`, table) and its one-line fix |
| `first_pass_i2c_master/` | Haiku and Sonnet `i2c_master` failures among the first 10 samples per cell |
| `first_pass_slave_spi_uart/` | Haiku, Sonnet (and two Opus screening) failures on `i2c_slave`, `spi_master`, `uart_fifo`, first 10 samples per cell |
| `topup_haiku_i2c_master/` | Haiku `i2c_master` failures in the top-up samples (`labels.jsonl`, `orig/`, `patched/`) |
| `topup_slave_spi_uart/` | Haiku and Sonnet top-up failures on the other three hard problems |
| `gptoss_easy/` | gpt-oss-120b on `prio_enc8`, `spi_slave_rx`, `sync_fifo` (bulk patch scripts and their result JSONs) |
| `gptoss_hard/` | gpt-oss-120b on the four hard problems (compile-fix and probe results) |

Notes
- The two first-pass directories have no `labels.jsonl`; their labels were entered by hand in
  `tools/merge_failure_labels.py`, which also merges the four later label files into the final table.
- Scripts here contain absolute paths to the original scratch location and are kept as a record, not as
  runnable tools. To re-check a patched design:
  `.venv/bin/python scripts/simulate.py --problem <problem> --design <patched.sv> --sim verilator`
- A patch is the smallest change that made the testbench pass; it shows where the defect is, not that the
  patched design is otherwise correct.
