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

Checked against the AP Memory APS6404L datasheet, rev 3.6 (command table 8.5,
power-up section 7, reset section 12, AC timing table 10).

- `QUAD = 1` (default), still in SPI mode (QE=0): Fast Read Quad `0xEB`
  (address on 4 lines, 6 wait clocks, data on 4 lines) and Quad Write `0x38`.
  `QUAD = 0`: plain `0x03` / `0x02`.
- 24-bit address, little-endian words. Full-word stores are one burst;
  byte and half-word stores are one single-byte write per enabled lane.
- Start-up: `POWERUP_CYCLES` with CE# high and SIO low (>= 150 us), then the
  required software reset: `0x66` Reset-Enable, `0x99` Reset, tRST >= 50 ns.
- SCLK = clk/2. At 25 MHz (the chip target):

| Mode | Word read | Word write | Longest CE# low |
| :--- | ---: | ---: | ---: |
| Quad (`0xEB`/`0x38`) | 62 cycles | 51 cycles | 2.28 us |
| SPI (`0x03`/`0x02`) | 134 cycles | 135 cycles | 5.16 us |

CE# low must stay under tCEM: 8 us standard grade, 4 us extended grade.
Quad mode meets both; SPI mode meets only the standard grade at 25 MHz.

**Supply voltage:** the APS6404L-SQN/SQH parts are 1.8 V (VDD 1.62-1.98 V).
The datasheet's part numbering has a 3 V option (`APS6404L-3...`). The stick
needs either that variant at 3.3 V or level shifting; to be confirmed when the
part is chosen.

## Not changed

The feeder activation buffer (4 x 512 x fp16 = 4 KB) stays on-chip. It is
read at 64 bits per cycle while the MAC tiles run; an SPI PSRAM moves about
0.5 bit per cycle at SCLK = clk/2, so feeding the tiles from it would be
roughly 128x slower.

## Verification

- `make -C sim test-psram`, for both `QUAD=1` and `QUAD=0`: reset sequence
  before any access; 600 random word/half-word/byte accesses against a Python
  reference memory; burst counts; one-cycle `done`; SCLK = clk/2; CE# low
  within tCEM. The model (`sim/models/psram_model.sv`) flags early access,
  unsupported commands, undriven lines and bus contention.
- Mutations caught: skipping the reset sequence; one quad wait cycle too few.
- `make -C sim test-soc`: runs on `ane_soc_tb` (SoC + PSRAM model). The
  firmware boot self-test does a word write/read, a byte write into the same
  word and a byte read through the CPU bus, then the original 5120 demo.
  A deliberately broken controller (wrong read byte order) fails this test.
