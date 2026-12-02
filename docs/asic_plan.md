# ANE USB3 accelerator: block plan (GF180MCU, wafer.space 1x0.5 slot)

Product: a USB3 stick that the host sees as an accelerator. The ANE ASIC sits
on the stick behind an off-the-shelf USB3 bridge chip.

Target: wafer.space 1x0.5 slot, $5,000 for 1,000 dies. Die 3.93 x 2.53 mm,
core 3048 x 1647 um = 5.02 mm². Pads available to the design: 46 bidir,
4 input, 4 analog, plus clk and rst_n. Process GF180MCU (`gf180mcuD`),
cells `gf180mcu_fd_sc_mcu7t5v0`, 25 MHz (template default).

Purpose: port the ANE (the M2-matched MAC core and its RISC-V SoC) from the
Tang Nano FPGA to an ASIC, with RAM moved off-chip. The chip should keep the
M2 arithmetic bit-exact, so the existing silicon vectors remain the reference.

## USB3: bridge chip, not on-die

USB 3.0 SuperSpeed needs a 5 Gbit/s SerDes PHY. The open GF180 kit has none,
and building one in 180 nm is not realistic; no open USB PHY for GF180 turned
up at all (USB 2.0 High-Speed needs analog IP too). So USB3 is handled by a
bridge chip on the stick:

- **Bridge:** Infineon EZ-USB FX3 class part. Its GPIF II parallel port runs
  up to 32 bit x 100 MHz (400 MB/s). In synchronous Slave FIFO mode the
  external device (the ASIC) is the master and drives the interface clock,
  so the ASIC can run it at its own 25 MHz with no clock-domain crossing.
  (Per Infineon AN65974; confirm against the datasheet.)
- **Width:** 16 bit (50 MB/s at 25 MHz). 32 bit would not fit the pad budget
  together with two PSRAMs.
- **Host side:** USB has no standard accelerator class. The stick enumerates
  as a vendor-class device with bulk endpoints (WinUSB on Windows via
  Microsoft OS descriptors, libusb on Linux/macOS, no kernel driver). A host
  runtime library exposes "load weights / submit job / read results".

## Blocks

| # | Block | Function | Area | Source |
| :--- | :--- | :--- | ---: | :--- |
| 1 | Pad ring + ID blocks | I/O pads, power pads, QR/shuttle/project ID | outside core | wafer.space template |
| 2 | Clock / reset | external 25 MHz clock, reset synchronizer (no PLL in the open GF180 kit) | ~0 | new, small |
| 3 | Control | PicoRV32 + boot ROM + bus decode. Runs job descriptors, not math | 0.23 mm² | measured |
| 4 | Host interface | 16-bit synchronous Slave-FIFO master to the USB3 bridge; command/data packets; bus master into the SoC. UART kept for bring-up | ~0.05 mm² | estimate |
| 5 | External memory | two QSPI PSRAM controllers (A: weights, B: activations + CPU data) | ~0.06 mm² | measured (SPI version) |
| 6 | Stream / DMA engine | moves weights and activation chunks from PSRAM into the core, results back | ~0.05 mm² | estimate |
| 7a | Activation buffer | 512 B on-chip (64 beats x 4 lanes x fp16) | 0.47 mm² | measured |
| 7b | Weight FIFO | 8 beats x 64 bit, shared | ~0.06 mm² | estimate (112 um²/bit) |
| 7c | MAC tiles x4 | weight decode, 4-lane fp16 multiply, fixed-point accumulate, fp16 convert, epilogue | 1.28 mm² | measured |
| | **Total cell area** | | **~2.2 mm²** | 44% of core |

"Measured" = yosys synthesis on the Mini (`asic/synth/synth_gf180.sh`).
Place-and-route adds clock tree, repair buffers and fill on top.
The template places at 35% target density (1.76 mm² of cells), so the plan is
about 0.4 mm² over that. Fallbacks: 3 tiles (~1.9 mm², 37%) or a 256 B
activation buffer (-0.23 mm²).

On-chip storage costs about 112 um² per bit as flip-flops (3.67 mm² for the
original 4 KB buffer). Every buffer is sized against that.

## Pads

| Group | Pads |
| :--- | ---: |
| USB3 bridge, 16-bit Slave FIFO (DQ[15:0], PCLK, SLCS#, SLWR#, SLRD#, SLOE#, PKTEND#, A[1:0], FLAGA, FLAGB) | 27 |
| PSRAM A (SCLK, CS#, IO0-3) | 6 |
| PSRAM B | 6 |
| UART RX/TX (bring-up) | 2 |
| Status / IRQ | 2 |
| **Total** | **43 of 46** |
| clk, rst_n | dedicated |

Signal voltage: the bridge's GPIF I/O and the PSRAMs run at 3.3 V, so the
chip runs at 3.3 V. The 7-track library has 3.0-3.6 V corners; the 25 MHz
target must be re-checked there (synthesis so far used the 5 V typical corner).

## Bandwidth is the constraint, not compute

A matrix-vector product uses each weight once. One tile consumes 4 fp16
weights per cycle (1.6 Gbit/s at 25 MHz). A quad PSRAM at SCLK = clk/2 gives
50 Mbit/s. Fed straight from PSRAM, a tile is idle >95% of the time.

The USB3 link (50 MB/s at 16 bit x 25 MHz) is 8x faster than one quad PSRAM
(6.25 MB/s). So data used once per job can stream straight from the host,
and the PSRAMs (2 x 8 MB) hold what is reused across jobs: a resident model,
activations, CPU data.

Two consequences for the design:

1. **Weight reuse across tiles.** The current feeder broadcasts one activation
   vector to all tiles, each with its own weight. Flipping that (one weight
   stream broadcast to all 4 tiles, each tile holding a different activation
   vector: 4 tokens or 4 conv positions) reuses every fetched weight 4 times.
2. **Weight compression is a bandwidth feature.** The ANE's own 4-bit palette
   format (16-entry fp16 LUT, already in `ane_fp16_unpack`) moves 4x more
   weights per PSRAM byte than fp16, and its 1-bit sparse mask skips zeros.
   Both are native ANE formats and should be kept. Any format beyond those
   (per-group scales, ternary) is an extension, not part of the port.

## Arithmetic

M2-compatible MAC kept, bit-exact by default. Optional: make the accumulator
grid a parameter (2^-16 = M2; finer grids for workloads with small products),
same 32-bit accumulator. One data point, from an LLM's layer-0 matmuls: the
worst case went from 9.2e-3 to 5.3e-4 relative error at 2^-20.

## Work items, in order

1. ~~Fix latches in `ane_fp16_adder`.~~ Done; equivalent on all 2^32 inputs.
2. ~~Accumulator grid parameter.~~ Done: `GRID`, `ACC_W` on `mac_engine`
   (defaults = M2, equivalent on all inputs; 20/32 and 24/40 tested).
3. ~~Quad mode in `psram_ctrl`.~~ Done, with the datasheet reset sequence.
   The second controller instance comes with the DMA engine (step 4).
4. Stream/DMA engine; feeder reworked to chunked, double-buffered activations.
5. Weight FIFO and weight-broadcast (batched) mode; feed the existing
   int4-palette and sparse formats from PSRAM.
6. Host interface: 16-bit Slave-FIFO master, packet protocol, bus master;
   simulate against a bridge-side behavioral model.
7. Map `ane_soc` into the template's `chip_core` and assign pads.
8. LibreLane place-and-route, static timing at 25 MHz at the 3.3 V corner, DRC/LVS.
9. Gate-level simulation against the M2 silicon vectors.

Off-chip, in parallel with the ASIC:

10. Bridge firmware: Slave FIFO configuration, vendor descriptors, OS descriptors.
11. Host runtime library (C, with Python bindings): device open, weight load, job submit, results.
12. Stick PCB: USB3 connector and impedance-controlled pairs, bridge,
    2 PSRAMs, 25 MHz oscillator, regulators from 5 V VBUS, die mounting.

Bring-up path before silicon: the same host interface RTL on an FPGA board
wired to an FX3 development kit, running the real bridge firmware and host
runtime.

## Open decisions

- Target workload for the chip demo (sets batching and buffer sizes).
- Weight-broadcast (batched) mode: yes/no. It changes the feeder and the tiles' inputs.
- Weight formats: ANE-native only (fp16, int4 palette, sparse), or extensions too.
- One or two PSRAMs (one saves 6 pads and a controller, halves bandwidth).
- 4 tiles at ~44% density or 3 tiles at ~37%.
- Die mounting on the stick: chip-on-board (wire-bonded bare die) or a
  packaged part. wafer.space ships bare dies and some CoB; package options to
  be confirmed.
