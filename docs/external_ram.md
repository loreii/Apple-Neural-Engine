# External RAM (ASIC branch)

For the ASIC target the on-chip 1024 x 32 program/stack RAM is removed, so the
die needs no SRAM macro. Firmware stays on-chip as a ROM; data and stack live
in an external SPI/QSPI PSRAM (APS6404L-class, 8 MB).

## Memory map

| Range | Target |
| :--- | :--- |
| `0x0000_0000`–`0x0000_03FF` | Firmware ROM, 256 words, on-chip logic (read-only) |
| `0x0000_0400`–`0x00FF_FFFF` | External PSRAM (24-bit byte address) |
| `0x1000_0000` | Feeder activation buffer (on-chip, unchanged) |
| `0x2000_0000` | ANE control / results (unchanged) |
| `0x3000_0000` | UART TX (unchanged) |

The stack pointer still starts at `0x0000_1000`, which is now in PSRAM.
Before this change the program region aliased every 4 KB; it is now linear.

## Pins

| Pin | Direction | SPI-mode use |
| :--- | :--- | :--- |
| `psram_sclk` | out | clock, `clk / 2` |
| `psram_cs_n` | out | chip select |
| `psram_io[0]` | out | MOSI |
| `psram_io[1]` | in | MISO |
| `psram_io[2]`, `psram_io[3]` | out, held high | WP# / HOLD# |

`psram_io_out`, `psram_io_oe` and `psram_io_in` carry all four lines, so a
later move to quad mode does not change the pinout.

## Controller (`rtl/soc/psram_ctrl.sv`)

- Commands: `0x03` READ, `0x02` WRITE, 24-bit address, little-endian words.
- Full-word stores are one burst. Byte and half-word stores are one
  single-byte WRITE per enabled lane.
- Waits `POWERUP_CYCLES` after reset (default 7500 = 150 us at 50 MHz).
- Latency at 50 MHz (SCLK 25 MHz): word read 134 cycles, word write 87 cycles.
  The CPU stalls on these through the PicoRV32 `mem_ready` handshake.

Timing figures (READ max 33 MHz, 150 us power-up) are taken from the
APS6404L datasheet and should be rechecked against the part that is chosen.

## Not changed

The feeder activation buffer (4 x 512 x fp16 = 4 KB) stays on-chip. It is
read at 64 bits per cycle while the MAC tiles run; an SPI PSRAM moves about
0.5 bit per cycle at SCLK = clk/2, so feeding the tiles from it would be
roughly 128x slower.

## Verification

- `make -C sim test-psram`: 600 random word/half-word/byte accesses against a
  Python reference memory through `sim/models/psram_model.sv`, burst counts,
  one-cycle `done`, SCLK = clk/2, zero protocol errors.
- `make -C sim test-soc`: runs on `ane_soc_tb` (SoC + PSRAM model). The
  firmware boot self-test does a word write/read, a byte write into the same
  word and a byte read through the CPU bus, then the original 5120 demo.
  A deliberately broken controller (wrong read byte order) fails this test.
