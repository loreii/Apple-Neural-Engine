SIM ?= verilator
TOPLEVEL_LANG = verilog

# Default target: Brick 1 (ane_fp16_unpack)
TOP  ?= ane_fp16_unpack
TEST ?= test_brick1

RTL_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/../rtl)

# Per-module RTL source lists
SRCS_ane_fp16_unpack     := $(RTL_DIR)/core/ane_fp16_unpack.sv
SRCS_m2_prod             := $(RTL_DIR)/core/m2_prod.sv
SRCS_m2_to_fp16          := $(RTL_DIR)/core/m2_to_fp16.sv
SRCS_m2_accum            := $(RTL_DIR)/core/m2_accum.sv
SRCS_m2_fp16_mul_away    := $(RTL_DIR)/core/m2_fp16_mul_away.sv
SRCS_ane_epilogue_goc    := \
	$(RTL_DIR)/core/ane_epilogue_goc.sv \
	$(RTL_DIR)/core/m2_fp16_mul_away.sv \
	$(RTL_DIR)/core/ane_fp16_multiplier.sv \
	$(RTL_DIR)/core/ane_fp16_adder.sv
SRCS_mac_engine          := \
	$(RTL_DIR)/core/mac_engine.sv \
	$(RTL_DIR)/core/ane_fp16_unpack.sv \
	$(RTL_DIR)/core/m2_prod.sv \
	$(RTL_DIR)/core/m2_accum.sv \
	$(RTL_DIR)/core/m2_to_fp16.sv \
	$(RTL_DIR)/core/m2_fp16_mul_away.sv \
	$(RTL_DIR)/core/ane_epilogue_goc.sv \
	$(RTL_DIR)/core/ane_fp16_multiplier.sv \
	$(RTL_DIR)/core/ane_fp16_adder.sv
SRCS_top                 := $(abspath $(RTL_DIR)/../fpga/top.sv) $(SRCS_mac_engine)
SRCS_ane_uart_tx         := $(RTL_DIR)/soc/ane_uart_tx.sv
SRCS_ane_prog_mem        := $(RTL_DIR)/soc/ane_prog_mem.sv
SRCS_ane_feeder          := \
	$(RTL_DIR)/soc/ane_feeder.sv \
	$(SRCS_mac_engine)
SRCS_psram_ctrl          := $(RTL_DIR)/soc/psram_ctrl.sv
SRCS_ane_soc             := \
	$(RTL_DIR)/soc/ane_soc.sv \
	$(RTL_DIR)/soc/ane_prog_mem.sv \
	$(RTL_DIR)/soc/psram_ctrl.sv \
	$(RTL_DIR)/soc/ane_uart_tx.sv \
	$(RTL_DIR)/soc/picorv32.v \
	$(SRCS_ane_feeder)

# Simulation-only tops: RTL + external PSRAM behavioral model
MODELS_DIR := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/models)
SRCS_psram_ctrl_tb       := \
	$(MODELS_DIR)/psram_ctrl_tb.sv \
	$(MODELS_DIR)/psram_model.sv \
	$(SRCS_psram_ctrl)
SRCS_ane_soc_tb          := \
	$(MODELS_DIR)/ane_soc_tb.sv \
	$(MODELS_DIR)/psram_model.sv \
	$(SRCS_ane_soc)

# Verified, lint-clean top modules (synthesizable RTL only).
# tang_nano_20k_top is retired on this branch: the ASIC target replaces the
# FPGA board wrapper, and ane_soc now exposes external-PSRAM pins.
VERIFIED_TOPS := ane_fp16_unpack m2_prod m2_to_fp16 m2_accum m2_fp16_mul_away ane_epilogue_goc mac_engine top ane_uart_tx ane_prog_mem psram_ctrl ane_feeder ane_soc

VERILOG_SOURCES ?= $(SRCS_$(TOP))
ifeq ($(strip $(VERILOG_SOURCES)),)
$(error No VERILOG_SOURCES defined for TOP=$(TOP). Add SRCS_$(TOP) to sim/Makefile)
endif

COCOTB_TOPLEVEL     = $(TOP)
COCOTB_TEST_MODULES = $(TEST)
SIM_BUILD           = sim_build/$(TOP)

# Optional PSRAM controller mode for psram_ctrl_tb (default quad).
ifneq ($(strip $(QUAD)),)
EXTRA_ARGS += -GQUAD=$(QUAD)
SIM_BUILD   = sim_build/$(TOP)_q$(QUAD)
endif

# Optional accumulator override for mac_engine (defaults = measured M2).
ifneq ($(strip $(GRID)$(ACC_W)),)
GRID  ?= 16
ACC_W ?= 32
EXTRA_ARGS += -GGRID=$(GRID) -GACC_W=$(ACC_W)
SIM_BUILD   = sim_build/$(TOP)_g$(GRID)_a$(ACC_W)
export GRID ACC_W
endif

# cocotb 2.x ignores WAVES for verilator; this writes dump.fst
EXTRA_ARGS += --trace-fst --trace-structs -Wall -Wno-DECLFILENAME
SIM_ARGS   += --trace

# Ensure `from oracle...` resolves
export PYTHONPATH := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..):$(PYTHONPATH)

include $(shell cocotb-config --makefiles)/Makefile.sim

.PHONY: lint lint-top lint-all test test-psram test-grid test-goc test-m2-prod test-m2-conv test-m2-accum test-m2-mac test-soc waves

lint:
	@for top in $(VERIFIED_TOPS); do \
		$(MAKE) lint-top TOP=$$top || exit 1; \
	done

lint-top:
	verilator --lint-only -Wall -Wno-DECLFILENAME --top-module $(TOP) $(SRCS_$(TOP))

lint-all:
	verilator --lint-only -Wall -Wno-DECLFILENAME $(wildcard $(RTL_DIR)/core/*.sv)

test:
	$(MAKE) TOP=ane_fp16_unpack TEST=test_brick1
	$(MAKE) TOP=m2_prod TEST=test_m2_prod
	$(MAKE) TOP=m2_to_fp16 TEST=test_m2_to_fp16
	$(MAKE) TOP=m2_accum TEST=test_m2_accum
	$(MAKE) TOP=ane_epilogue_goc TEST=test_epilogue_goc
	$(MAKE) TOP=mac_engine TEST=test_mac_engine_m2
	$(MAKE) TOP=top TEST=test_fpga_top
	$(MAKE) test-psram
	$(MAKE) test-grid
	$(MAKE) TOP=ane_soc_tb TEST=test_ane_soc

test-psram:
	$(MAKE) TOP=psram_ctrl_tb TEST=test_psram_ctrl QUAD=1
	$(MAKE) TOP=psram_ctrl_tb TEST=test_psram_ctrl QUAD=0

# mac_engine with non-default accumulators, checked against the oracle
test-grid:
	$(MAKE) TOP=mac_engine TEST=test_mac_engine_grid GRID=16 ACC_W=32
	$(MAKE) TOP=mac_engine TEST=test_mac_engine_grid GRID=20 ACC_W=32
	$(MAKE) TOP=mac_engine TEST=test_mac_engine_grid GRID=24 ACC_W=40

test-goc:
	$(MAKE) TOP=ane_epilogue_goc TEST=test_epilogue_goc

test-m2-prod:
	$(MAKE) TOP=m2_prod TEST=test_m2_prod

test-m2-conv:
	$(MAKE) TOP=m2_to_fp16 TEST=test_m2_to_fp16

test-m2-accum:
	$(MAKE) TOP=m2_accum TEST=test_m2_accum

test-m2-mac:
	$(MAKE) TOP=mac_engine TEST=test_mac_engine_m2

test-soc:
	$(MAKE) TOP=ane_soc_tb TEST=test_ane_soc

waves:
	gtkwave dump.fst &
