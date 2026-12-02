import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge

from oracle.fp16_utils import float_to_fp16_bits, fp16_bits_to_float


async def _decode_uart_pin_bytes(dut, num_bytes: int, clk_div: int) -> list[int]:
    """Decode raw 8N1 serial frames directly from the physical `dut.uart_tx` output pin."""
    rx_bytes: list[int] = []
    while len(rx_bytes) < num_bytes:
        await RisingEdge(dut.clk)
        if int(dut.uart_tx.value) == 0:
            for _ in range((clk_div // 2) - 1):
                await RisingEdge(dut.clk)
            assert int(dut.uart_tx.value) == 0, "False start bit on uart_tx"

            val = 0
            for bit_i in range(8):
                for _ in range(clk_div):
                    await RisingEdge(dut.clk)
                val |= (int(dut.uart_tx.value) & 1) << bit_i

            for _ in range(clk_div):
                await RisingEdge(dut.clk)
            assert int(dut.uart_tx.value) == 1, "Missing stop bit on uart_tx"
            rx_bytes.append(val)
    return rx_bytes


@cocotb.test()
async def test_soc_picorv32_4tile_prints_5120(dut):
    """Boot PicoRV32 SoC with 4 M2 mac_engine tiles; verify [4096]+[1]*1024 returns 5120 (0x6D00) over UART.

    Runs on `ane_soc_tb` (SoC + external PSRAM model). The firmware's boot
    self-test writes and reads the external RAM through the CPU bus first; a
    failure there prints 'X' instead of the result.
    """
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.rst_n.value = 0
    for _ in range(5):
        await RisingEdge(dut.clk)
    dut.rst_n.value = 1

    clk_div = int(dut.UART_CLK_DIV.value)
    pin_task = cocotb.start_soon(_decode_uart_pin_bytes(dut, num_bytes=6, clk_div=clk_div))

    strobe_bytes: list[int] = []
    saw_feeder_busy = False
    saw_feeder_done = False

    # Extra budget: PSRAM power-up wait plus the boot RAM self-test.
    max_cycles = 35000 + (60 * clk_div) + int(dut.POWERUP_CYCLES.value) + 2000
    for cyc in range(max_cycles):
        await RisingEdge(dut.clk)
        assert int(dut.cpu_trap.value) == 0, f"PicoRV32 trapped at cycle {cyc}"

        if int(dut.feeder_busy.value) == 1:
            saw_feeder_busy = True
        if int(dut.feeder_done.value) == 1:
            saw_feeder_done = True

        if int(dut.uart_byte_valid.value) == 1:
            b = int(dut.uart_byte_data.value)
            strobe_bytes.append(b)
            if b == 10:  # '\n'
                break

    pin_bytes = await pin_task

    strobe_str = bytes(strobe_bytes).decode("ascii")
    pin_str = bytes(pin_bytes).decode("ascii")

    cocotb.log.info(f"UART serial output: {pin_str!r} (tile0_result=0x{int(dut.tile0_result.value):04X})")

    assert saw_feeder_busy, "Feeder never went busy"
    assert saw_feeder_done, "Feeder never latched mac_last done"
    assert int(dut.tile0_result.value) == float_to_fp16_bits(5120.0), (
        f"Expected tile0_result=0x6D00 (5120.0), got 0x{int(dut.tile0_result.value):04X} "
        f"({fp16_bits_to_float(int(dut.tile0_result.value))})"
    )
    assert strobe_str == "5120\r\n", f"Expected UART byte stream '5120\\r\\n', got {strobe_str!r}"
    assert pin_str == "5120\r\n", f"Expected physical uart_tx pin waveform '5120\\r\\n', got {pin_str!r}"

    # The boot self-test must have reached the external RAM:
    #   sw (1 burst, 4 bytes), lw, sb (1 burst, 1 byte), lw, lbu  -> 5 bursts.
    bursts = int(dut.psram_bursts.value)
    written = int(dut.psram_bytes_written.value)
    errors = int(dut.psram_errors.value)
    cocotb.log.info(f"External PSRAM: {bursts} bursts, {written} bytes written, {errors} protocol errors")
    assert errors == 0, f"PSRAM model reported {errors} protocol errors"
    assert bursts == 5, f"Expected 5 PSRAM bursts from the boot self-test, saw {bursts}"
    assert written == 5, f"Expected 5 bytes written to PSRAM (one word + one byte), saw {written}"
