"""mac_engine with a non-default accumulator (GRID / ACC_W) vs the oracle.

The oracle (oracle/m2_mac.py) reads GRID and LIMIT as module globals, so the
measured M2 rounding rules are reused unchanged with a different grid step.
LIMIT is set to the hardware's saturation point, 2^(ACC_W-1) units.

Run with:  make TOP=mac_engine TEST=test_mac_engine_grid GRID=20 ACC_W=32
"""

import os
import random

import cocotb
from cocotb.clock import Clock

from oracle import m2_mac
from test_mac_engine_m2 import ONE, Tally, _dot, _reset, expected_dot

GRID = int(os.environ.get("GRID", "16"))
ACC_W = int(os.environ.get("ACC_W", "32"))


@cocotb.test()
async def test_grid_random_vs_oracle(dut):
    assert int(dut.GRID.value) == GRID and int(dut.ACC_W.value) == ACC_W, (
        f"DUT built with GRID={int(dut.GRID.value)} ACC_W={int(dut.ACC_W.value)}, "
        f"test expects {GRID}/{ACC_W}")
    m2_mac.GRID = GRID
    m2_mac.LIMIT = 1 << (ACC_W - 1)
    try:
        cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
        await _reset(dut)
        rng = random.Random(7000 + GRID * 100 + ACC_W)
        t = Tally()
        ranges = [
            (0, 0xFFFF),          # everything incl. NaN/inf/denormals
            (0x2000, 0x5800),     # typical magnitudes
            (0x0000, 0x0400),     # denormals
            (0x0400, 0x2400),     # small products: where the grid step matters
            (0x7000, 0x7BFF),     # large: overflow paths
            (0x4C00, 0x5C00),     # sums near the (smaller) saturation point
        ]
        for idx in range(3000):
            K = rng.choice([1, 2, 3, 4, 5, 8, 16, 33, 64, 200])
            lo, hi = rng.choice(ranges)
            x = [rng.randint(lo, hi) ^ (rng.getrandbits(1) << 15) for _ in range(K)]
            w = [rng.randint(lo, hi) ^ (rng.getrandbits(1) << 15) for _ in range(K)]
            bias = rng.choice([0, 0, rng.randint(0, 0xFFFF)])
            gain = rng.choice([ONE, ONE, rng.randint(0, 0xFFFF)])
            relu = rng.random() < 0.3
            dut.bias_in.value = bias
            dut.gain_in.value = gain
            dut.act_mode.value = int(relu)
            t.check(f"GRID={GRID} ACC_W={ACC_W}", await _dot(dut, x, w, rng),
                    expected_dot(x, w, bias, gain, relu), f"#{idx} K={K}")
        t.report(cocotb.log)
    finally:
        m2_mac.GRID = 16
        m2_mac.LIMIT = 1 << 31
