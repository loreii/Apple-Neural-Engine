#!/bin/bash
# Area estimate for ane_soc on GF180MCU (wafer.space), pre-place-and-route.
#
#   PDK_ROOT=~/pdk-gf180 ./asic/synth/synth_gf180.sh [TOP] [NUM_TILES]
#
# sv2v -> yosys generic synth -> map flops and logic to the 7-track 5V cell
# library used by the wafer.space template -> per-module area report.
# Corner: typical (tt, 25C, 5.0V). ABC delay target = 40 ns (25 MHz, the
# template's default clock).
set -euo pipefail

TOP=${1:-ane_soc}
NUM_TILES=${2:-4}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PDK_ROOT=${PDK_ROOT:-$HOME/pdk-gf180}
SCL=gf180mcu_fd_sc_mcu7t5v0
LIB=$PDK_ROOT/gf180mcuD/libs.ref/$SCL/lib/${SCL}__tt_025C_5v00.lib
OUT=$ROOT/asic/synth/out/${TOP}_t${NUM_TILES}
mkdir -p "$OUT"

[ -f "$LIB" ] || { echo "liberty not found: $LIB" >&2; exit 1; }

SRCS=(
  rtl/soc/ane_soc.sv rtl/soc/ane_prog_mem.sv rtl/soc/psram_ctrl.sv
  rtl/soc/ane_uart_tx.sv rtl/soc/ane_feeder.sv
  rtl/core/mac_engine.sv rtl/core/ane_fp16_unpack.sv rtl/core/m2_prod.sv
  rtl/core/m2_accum.sv rtl/core/m2_to_fp16.sv rtl/core/m2_fp16_mul_away.sv
  rtl/core/ane_epilogue_goc.sv rtl/core/ane_fp16_multiplier.sv
  rtl/core/ane_fp16_adder.sv
)

cd "$ROOT"
sv2v "${SRCS[@]}" -w "$OUT/design.v"

# Extra parameter overrides, e.g. CHPARAM_EXTRA="-set BRAM_BEATS 64 ane_feeder"
CHPARAM=""
if [ "$TOP" = "ane_soc" ]; then CHPARAM="chparam -set NUM_TILES $NUM_TILES ane_soc"; fi
if [ -n "${CHPARAM_EXTRA:-}" ]; then CHPARAM="$CHPARAM
chparam ${CHPARAM_EXTRA}"; fi

cat > "$OUT/synth.ys" <<EOF
read_verilog $OUT/design.v
read_verilog rtl/soc/picorv32.v
$CHPARAM
hierarchy -check -top $TOP
synth -top $TOP
dfflibmap -liberty $LIB
abc -liberty $LIB -D 40000
opt_clean -purge
tee -o $OUT/stat.txt stat -liberty $LIB
write_verilog -noattr $OUT/netlist.v
EOF

yosys -q -l "$OUT/yosys.log" -s "$OUT/synth.ys"
echo "report: $OUT/stat.txt"
