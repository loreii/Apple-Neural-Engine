"""psram_ctrl against the PSRAM behavioral model.

Random word, half-word and byte writes interleaved with word reads, checked
against a Python reference memory. Also checks burst counts, the one-cycle
`done` pulse, SCLK = clk/2, and that the model saw no protocol errors.
"""

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge

N_OPS = 600
WINDOW_WORDS = 64          # small window so reads mostly hit written data
STROBES = [0b1111, 0b0001, 0b0010, 0b0100, 0b1000, 0b0011, 0b1100, 0b0101]


async def reset(dut):
    dut.start.value = 0
    dut.addr.value = 0
    dut.wstrb.value = 0
    dut.wdata.value = 0
    dut.rst_n.value = 0
    for _ in range(4):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1


async def transact(dut, addr: int, wstrb: int, wdata: int) -> tuple[int, int]:
    """Issue one access; return (rdata, cycles until done)."""
    while int(dut.busy.value):
        await RisingEdge(dut.clk)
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


@cocotb.test()
async def test_random_traffic(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())   # 50 MHz
    await reset(dut)

    rng = random.Random(1234)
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
        f"expected {exp_bursts} CS# bursts, model saw {int(dut.n_bursts.value)}")
    cocotb.log.info(
        f"{N_OPS} ops OK, {exp_bursts} bursts; read latency {min(rd_cycles)} cycles, "
        f"full-word write latency {min(wr_cycles)} cycles")


@cocotb.test()
async def test_sclk_is_half_clk(dut):
    cocotb.start_soon(Clock(dut.clk, 20, unit="ns").start())
    await reset(dut)
    while int(dut.busy.value):
        await RisingEdge(dut.clk)
    dut.addr.value = 0x400
    dut.wstrb.value = 0
    dut.start.value = 1
    await RisingEdge(dut.clk)
    dut.start.value = 0
    edges = []
    prev = 0
    for cyc in range(400):
        await RisingEdge(dut.clk)
        cur = int(dut.psram_sclk.value)
        if cur and not prev:
            edges.append(cyc)
        prev = cur
        if int(dut.done.value):
            break
    gaps = {b - a for a, b in zip(edges, edges[1:])}
    assert len(edges) == 64, f"expected 64 SCLK pulses for a read, got {len(edges)}"
    assert gaps == {2}, f"SCLK period must be 2 clk cycles, saw {gaps}"
