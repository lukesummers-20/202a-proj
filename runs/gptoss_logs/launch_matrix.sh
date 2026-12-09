#!/bin/zsh
# gpt-oss-120b format matrix. Easy set: 3 problems x 4 formats x 30 (3 chunks of 10). Hard set: 4 x 4 x 10 (2 chunks of 5).
cd /Users/luke/Desktop/ucla/202a-proj
run() { .venv/bin/python scripts/run_matrix.py --run-id $1 --problems $2 --formats $3 --dialects sv --provider openai --model openai/gpt-oss-120b --n $4 --seed0 $5 --temperature 1.0 --max-tokens 32000 --sim both --sim-timeout 900 > runs/gptoss_logs/$1.log 2>&1 }
for p in prio_enc8 spi_slave_rx sync_fifo; do for f in prose table wave combined; do for c in 0 1 2; do run gptoss_fmt_${p}_${f}_c$c $p $f 10 $((c*10)) & done; done; done
for p in i2c_slave spi_master uart_fifo i2c_master; do for f in prose table wave combined; do for c in 0 1; do run gptoss_hard_${p}_${f}_c$c $p $f 5 $((100+c*5)) & done; done; done
wait
echo finished; grep -L "^done" runs/gptoss_logs/gptoss_fmt_*.log runs/gptoss_logs/gptoss_hard_*.log
