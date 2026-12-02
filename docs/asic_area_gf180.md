# GF180 area estimate (wafer.space)

Synthesis only, before place-and-route: `asic/synth/synth_gf180.sh`, yosys
0.71, sv2v, `gf180mcuD` at commit `2fdf40d5` (the PDK the wafer.space
template pins), `gf180mcu_fd_sc_mcu7t5v0` typical corner, 25 MHz ABC target.
Cell area only: clock tree, timing repair buffers, fill and the power grid
come on top during place-and-route.

## Where the area goes (original configuration: 4 tiles, 4 KB buffer)

| Block | Cell area |
| :--- | ---: |
| Feeder activation buffer, 4 x 512 x fp16 (32,832 flip-flops) | 3.67 mm² |
| MAC tiles, 4 x 0.32 | 1.28 mm² |
| PicoRV32 | 0.22 mm² |
| PSRAM controller, ROM, UART, glue | 0.05 mm² |
| **Total** | **5.22 mm²** |

The 512 x 8 GF180 SRAM macro is 432 x 485 um (0.21 mm² for 512 bytes), so
the 4 KB buffer would need 1.68 mm² of macros. That is too big for the
cheaper slots either way.

## Configurations vs slots

| Tiles | Buffer | Cell area | 0.5x0.5 (1.73 mm² core, $3,000) | 1x0.5 (5.02 mm² core, $5,000) |
| :--- | :--- | ---: | :--- | :--- |
| 1 | 16 beats (128 B) | 0.71 mm² | 41% density | 14% |
| 1 | 64 beats (512 B) | 1.06 mm² | 61% (risky) | 21% |
| 2 | 64 beats | 1.39 mm² | 80% (no) | 28% |
| 4 | 64 beats | 2.04 mm² | no | 41% |
| 4 | 512 beats (4 KB) | 5.22 mm² | no | no |

The wafer.space template places at 35% target density.

A buffer smaller than the dot-product length needs the feeder to stream
activations in chunks (from the external PSRAM). The current feeder loads
the whole vector first, so the smaller rows are area figures only.

## Latches (fixed)

`ane_fp16_adder` used to synthesize with latches: sv2v turned the `break` in
its normalization loop into a conditionally assigned variable. The loop now
scans upward with the last hit winning, which yields the same leading-zero
count. Proven identical to the original on all 2^32 input pairs
(`make -C sim/equiv adder`); the SoC synthesizes with 0 latches.
