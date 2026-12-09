# Waveform-spec generators

`spec_wave.md` of three OpenCores-derived problems is generated, not hand-drawn: each script builds the WaveDrom
JSON column by column so that edge positions and cycle counts stay consistent across diagrams.

    .venv/bin/python tools/wavegen/i2c_slave.py  problems/i2c_slave/spec_wave.md
    .venv/bin/python tools/wavegen/i2c_master.py problems/i2c_master/spec_wave.md
    .venv/bin/python tools/wavegen/spi_master.py problems/spi_master/spec_wave.md

Each reproduces the checked-in file byte for byte (verified 2026-12-08). `uart_fifo/spec_wave.md` and the three
pilot problems' waveform specs were written by hand and have no generator.
