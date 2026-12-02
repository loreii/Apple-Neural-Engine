"""psram_ctrl against the APS6404L-class PSRAM behavioral model.

Runs for QUAD=1 ('hEB / 'h38) and QUAD=0 ('h03 / 'h02):
  * the start-up reset sequence ('h66, 'h99) completes before any access
  * random word, half-word and byte writes interleaved with word reads,
    checked against a Python reference memory
  * burst counts, one-cycle `done`, SCLK = clk/2, CE# low time within tCEM
  * the model saw no protocol errors (incl. bus contention)
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge

N_OPS = 600
WINDOW_WORDS = 64          # small window so reads mostly hit written data
STROBES = [0b1111, 0b0001, 0b0010, 0b0100, 0b1000, 0b0011, 0b1100, 0b0101]
CLK_NS = 40                # 25 MHz, the chip's target clock
# CE# low limit tCEM (datasheet table 10): 4 us extended grade, 8 us standard.
# Quad mode must meet the extended grade. The SPI fallback (64 SCLK per word
# read = 5.1 us at 25 MHz) only meets the standard grade.
TCEM_NS = {1: 4000, 0: 8000}


async def reset(dut):
    dut.start.value = 0
    dut.addr.value = 0
    dut.wstrb.value = 0
    dut.wdata.value = 0
    dut.rst_n.value = 0
    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1


async def wait_ready(dut):
    for _ in range(5000):
        if not int(dut.busy.value):
            return
        await RisingEdge(dut.clk)
    raise AssertionError("controller never left start-up")


async def transact(dut, addr: int, wstrb: int, wdata: int) -> tuple[int, int]:
    """Issue one access; return (rdata, cycles until done)."""
    await wait_ready(dut)
    dut.addr.value = addr
    dut.wstrb.value = wstrb
    dut.wdata.value = wdata
    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0
    cycles = 0
    while True:
        await RisingEdge(dut.clk)
        cycles += 1
        if int(dut.done.value):
            rdata = int(dut.rdata.value)
            await RisingEdge(dut.clk)
            assert int(dut.done.value) == 0, "done must be a one-cycle pulse"
            return rdata, cycles
        assert cycles < 2000, "controller hung"


async def cs_low_monitor(dut, worst: list):
    low = 0
    while True:
        await RisingEdge(dut.clk)
        if int(dut.psram_cs_n.value) == 0:
            low += 1
            worst[0] = max(worst[0], low)
        else:
            low = 0


@cocotb.test()
async def test_reset_sequence_first(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await reset(dut)
    assert int(dut.reset_done.value) == 0
    await wait_ready(dut)
    assert int(dut.reset_done.value) == 1, "controller left start-up without the 'h66/'h99 reset"
    assert int(dut.errors.value) == 0, f"{int(dut.errors.value)} protocol errors during start-up"


@cocotb.test()
async def test_random_traffic(dut):
    quad = int(dut.QUAD.value)
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await reset(dut)
    worst = [0]
    cocotb.start_soon(cs_low_monitor(dut, worst))

    rng = random.Random(1234 + quad)
    ref = bytearray(WINDOW_WORDS * 4)
    exp_bursts = 0
    rd_cycles, wr_cycles = [], []

    for _ in range(N_OPS):
        w = rng.randrange(WINDOW_WORDS)
        addr = 0x400 + 4 * w
        off = addr - 0x400
        if rng.random() < 0.5:
            wstrb = rng.choice(STROBES)
            data = rng.getrandbits(32)
            _, cyc = await transact(dut, addr, wstrb, data)
            if wstrb == 0b1111:
                wr_cycles.append(cyc)
            for b in range(4):
                if wstrb >> b & 1:
                    ref[off + b] = (data >> (8 * b)) & 0xFF
            exp_bursts += 1 if wstrb == 0b1111 else bin(wstrb).count("1")
        else:
            rdata, cyc = await transact(dut, addr, 0, 0)
            rd_cycles.append(cyc)
            exp = int.from_bytes(ref[off:off + 4], "little")
            assert rdata == exp, f"read 0x{addr:06x}: got 0x{rdata:08x}, expected 0x{exp:08x}"
            exp_bursts += 1

    await RisingEdge(dut.clk)
    assert int(dut.errors.value) == 0, f"PSRAM model reported {int(dut.errors.value)} protocol errors"
    assert int(dut.n_bursts.value) == exp_bursts, (
        f"expected {exp_bursts} bursts, model saw {int(dut.n_bursts.value)}")
    cs_low_ns = worst[0] * CLK_NS
    assert cs_low_ns <= TCEM_NS[quad], f"CE# low {cs_low_ns} ns exceeds tCEM {TCEM_NS[quad]} ns"
    cocotb.log.info(
        f"QUAD={quad}: {N_OPS} ops OK, {exp_bursts} bursts; word read {min(rd_cycles)} cycles, "
        f"word write {min(wr_cycles)} cycles; longest CE# low {cs_low_ns} ns")


@cocotb.test()
async def test_sclk_is_half_clk(dut):
    quad = int(dut.QUAD.value)
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    await reset(dut)
    await wait_ready(dut)
    dut.addr.value = 0x400
    dut.wstrb.value = 0
    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0
    edges, prev = [], 0
    for cyc in range(400):
        await RisingEdge(dut.clk)
        cur = int(dut.psram_sclk.value)
        if cur and not prev:
            edges.append(cyc)
        prev = cur
        if int(dut.done.value):
            break
    want = 8 + 6 + 6 + 8 if quad else 8 + 24 + 32
    gaps = {b - a for a, b in zip(edges, edges[1:])}
    assert len(edges) == want, f"expected {want} SCLK pulses for a read, got {len(edges)}"
    assert gaps == {2}, f"SCLK period must be 2 clk cycles, saw {gaps}"
