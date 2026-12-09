# Parked CVDP candidates (not part of the problem set)

Eight NVIDIA CVDP spec-to-RTL problems that were set up for the difficulty screen (`scripts/cvdp_screen.py
--problems <id>`): `problem.yaml`, headers and a prose spec only. They have no reference, testbench, mutants,
table or waveform spec, so they are kept out of `problems/` (where `make check` and `make audit` expect complete
problems). They were dropped from the final set after Haiku passed 35/35 samples on the rewritten prose specs (`runs/cvdp_screen2`);
see `checkpoint2/scope_lock.md`.

Note: `cvdp_screen.py --problems` builds prompts through `generate.build_prompt`, which reads `problems/<id>/`.
To rerun that screen, move the wanted directory back into `problems/` first.
