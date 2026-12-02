# Exhaustive equivalence checks: rewritten/parameterized RTL vs the frozen
# upstream originals (*_orig.sv, copied from 123-code/Apple-Neural-Engine
# 57c9eb1 with the module renamed). Each check covers every 32-bit input.
#
#   make -C sim/equiv          # all three, ~2 min each on an M4 Pro
#
# adder : ane_fp16_adder (latch-free LZC)        vs original, all 2^32 (a, b)
# prod  : m2_prod  (GRID=16, ACC_W=32 defaults)  vs original, all 2^32 (x, w)
# conv  : m2_to_fp16 (defaults)                  vs original, all 2^32 acc + st sweep

RTL := ../../rtl/core
VFLAGS := -Wall -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-MULTITOP -O3 --cc --exe --build -j 8

.PHONY: all adder prod conv clean
all: adder prod conv

obj_adder/equiv: adder_equiv.sv adder_equiv.cpp ane_fp16_adder_orig.sv $(RTL)/ane_fp16_adder.sv
	verilator $(VFLAGS) --Mdir obj_adder --top-module adder_equiv adder_equiv.sv \
		$(RTL)/ane_fp16_adder.sv ane_fp16_adder_orig.sv adder_equiv.cpp -o equiv

obj_prod/equiv: m2_equiv.sv prod_equiv.cpp m2_prod_orig.sv $(RTL)/m2_prod.sv
	verilator $(VFLAGS) --Mdir obj_prod --top-module prod_equiv m2_equiv.sv \
		$(RTL)/m2_prod.sv m2_prod_orig.sv prod_equiv.cpp -o equiv

obj_conv/equiv: m2_equiv.sv conv_equiv.cpp m2_to_fp16_orig.sv $(RTL)/m2_to_fp16.sv
	verilator $(VFLAGS) --Mdir obj_conv --top-module conv_equiv m2_equiv.sv \
		$(RTL)/m2_to_fp16.sv m2_to_fp16_orig.sv conv_equiv.cpp -o equiv

adder: obj_adder/equiv
	./obj_adder/equiv
prod: obj_prod/equiv
	./obj_prod/equiv
conv: obj_conv/equiv
	./obj_conv/equiv

clean:
	rm -rf obj_* *.log
