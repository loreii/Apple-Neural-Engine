#!/usr/bin/env python3
"""
Self-contained RV32I assembler for the PicoRV32 ANE feeder host firmware.

The firmware performs zero dot-product arithmetic on the CPU:
  1. Writes the 1025-element probe vector ([4096.0] + [1.0] * 1024) into the
     Feeder Activation Block RAM at 0x1000_0000, and zeros the 3 tail lanes
     of the final 4-lane beat (indices 1025..1027).
  2. Writes length = 1025 to Feeder REG_LEN (0x2000_0000) and sets the start
     bit in REG_CTRL (0x2000_0004).
  3. Polls REG_STATUS (0x2000_0008) until `mac_last` (bit 0) asserts.
  4. Reads `mac_result` from all 4 `mac_engine` tiles (0x2000_0010..0x2000_001C).
  5. Converts the resulting fp16 bit-pattern to integer decimal ASCII and
     prints it over UART (0x3000_0000), outputting "5116\\r\\n".
"""

from __future__ import annotations
from pathlib import Path


REG_MAP = {
    "zero": 0, "ra": 1, "sp": 2, "gp": 3, "tp": 4,
    "t0": 5, "t1": 6, "t2": 7,
    "s0": 8, "s1": 9,
    "a0": 10, "a1": 11, "a2": 12, "a3": 13, "a4": 14, "a5": 15,
    "a6": 16, "a7": 17,
    "s2": 18, "s3": 19, "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "s8": 24, "s9": 25, "s10": 26, "s11": 27,
    "t3": 28, "t4": 29, "t5": 30, "t6": 31,
}


def r(name: str) -> int:
    return REG_MAP[name]


def enc_r(funct7: int, rs2: int, rs1: int, funct3: int, rd: int, opcode: int = 0x33) -> int:
    return ((funct7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_i(imm: int, rs1: int, funct3: int, rd: int, opcode: int = 0x13) -> int:
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_s(imm: int, rs2: int, rs1: int, funct3: int = 0x2, opcode: int = 0x23) -> int:
    imm12 = imm & 0xFFF
    return ((imm12 >> 5) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((imm12 & 0x1F) << 7) | (opcode & 0x7F)


def enc_b(offset: int, rs2: int, rs1: int, funct3: int, opcode: int = 0x63) -> int:
    assert offset % 2 == 0, f"Unaligned branch offset {offset}"
    imm = offset & 0x1FFF
    b12 = (imm >> 12) & 1
    b11 = (imm >> 11) & 1
    b10_5 = (imm >> 5) & 0x3F
    b4_1 = (imm >> 1) & 0xF
    return (b12 << 31) | (b10_5 << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | (b4_1 << 8) | (b11 << 7) | (opcode & 0x7F)


def enc_u(imm20: int, rd: int, opcode: int = 0x37) -> int:
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


def enc_j(offset: int, rd: int, opcode: int = 0x6F) -> int:
    assert offset % 2 == 0, f"Unaligned jump offset {offset}"
    imm = offset & 0x1FFFFF
    b20 = (imm >> 20) & 1
    b19_12 = (imm >> 12) & 0xFF
    b11 = (imm >> 11) & 1
    b10_1 = (imm >> 1) & 0x3FF
    return (b20 << 31) | (b10_1 << 21) | (b11 << 20) | (b19_12 << 12) | ((rd & 0x1F) << 7) | (opcode & 0x7F)


class Asm:
    def __init__(self) -> None:
        self.insns: list[tuple[str, object]] = []
        self.labels: dict[str, int] = {}

    def label(self, name: str) -> None:
        self.labels[name] = len(self.insns) * 4

    def emit(self, comment: str, fn) -> None:
        self.insns.append((comment, fn))

    def lui(self, rd: str, imm20: int) -> None:
        self.emit(f"lui   {rd}, 0x{imm20 & 0xFFFFF:05x}", lambda _pc: enc_u(imm20, r(rd), 0x37))

    def addi(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(f"addi  {rd}, {rs1}, {imm}", lambda _pc: enc_i(imm, r(rs1), 0x0, r(rd), 0x13))

    def andi(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(f"andi  {rd}, {rs1}, 0x{imm & 0xFFF:x}", lambda _pc: enc_i(imm, r(rs1), 0x7, r(rd), 0x13))

    def ori(self, rd: str, rs1: str, imm: int) -> None:
        self.emit(f"ori   {rd}, {rs1}, 0x{imm & 0xFFF:x}", lambda _pc: enc_i(imm, r(rs1), 0x6, r(rd), 0x13))

    def slli(self, rd: str, rs1: str, shamt: int) -> None:
        self.emit(f"slli  {rd}, {rs1}, {shamt}", lambda _pc: enc_i(shamt & 0x1F, r(rs1), 0x1, r(rd), 0x13))

    def srli(self, rd: str, rs1: str, shamt: int) -> None:
        self.emit(f"srli  {rd}, {rs1}, {shamt}", lambda _pc: enc_i(shamt & 0x1F, r(rs1), 0x5, r(rd), 0x13))

    def add(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"add   {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x00, r(rs2), r(rs1), 0x0, r(rd)))

    def sub(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"sub   {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x20, r(rs2), r(rs1), 0x0, r(rd)))

    def and_(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"and   {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x00, r(rs2), r(rs1), 0x7, r(rd)))

    def or_(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"or    {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x00, r(rs2), r(rs1), 0x6, r(rd)))

    def sll(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"sll   {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x00, r(rs2), r(rs1), 0x1, r(rd)))

    def srl(self, rd: str, rs1: str, rs2: str) -> None:
        self.emit(f"srl   {rd}, {rs1}, {rs2}", lambda _pc: enc_r(0x00, r(rs2), r(rs1), 0x5, r(rd)))

    def lw(self, rd: str, imm: int, rs1: str) -> None:
        self.emit(f"lw    {rd}, {imm}({rs1})", lambda _pc: enc_i(imm, r(rs1), 0x2, r(rd), 0x03))

    def sw(self, rs2: str, imm: int, rs1: str) -> None:
        self.emit(f"sw    {rs2}, {imm}({rs1})", lambda _pc: enc_s(imm, r(rs2), r(rs1), 0x2, 0x23))

    def sb(self, rs2: str, imm: int, rs1: str) -> None:
        self.emit(f"sb    {rs2}, {imm}({rs1})", lambda _pc: enc_s(imm, r(rs2), r(rs1), 0x0, 0x23))

    def lbu(self, rd: str, imm: int, rs1: str) -> None:
        self.emit(f"lbu   {rd}, {imm}({rs1})", lambda _pc: enc_i(imm, r(rs1), 0x4, r(rd), 0x03))

    def beq(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(f"beq   {rs1}, {rs2}, {target}", lambda pc: enc_b(self.labels[target] - pc, r(rs2), r(rs1), 0x0))

    def bne(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(f"bne   {rs1}, {rs2}, {target}", lambda pc: enc_b(self.labels[target] - pc, r(rs2), r(rs1), 0x1))

    def blt(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(f"blt   {rs1}, {rs2}, {target}", lambda pc: enc_b(self.labels[target] - pc, r(rs2), r(rs1), 0x4))

    def bge(self, rs1: str, rs2: str, target: str) -> None:
        self.emit(f"bge   {rs1}, {rs2}, {target}", lambda pc: enc_b(self.labels[target] - pc, r(rs2), r(rs1), 0x5))

    def jal(self, rd: str, target: str) -> None:
        self.emit(f"jal   {rd}, {target}", lambda pc: enc_j(self.labels[target] - pc, r(rd)))

    def jalr(self, rd: str, rs1: str, imm: int = 0) -> None:
        self.emit(f"jalr  {rd}, {imm}({rs1})", lambda _pc: enc_i(imm, r(rs1), 0x0, r(rd), 0x67))

    def assemble(self) -> tuple[list[int], list[str]]:
        words: list[int] = []
        lines: list[str] = []
        rev_labels = {pc: name for name, pc in self.labels.items()}
        for idx, (text, fn) in enumerate(self.insns):
            pc = idx * 4
            if pc in rev_labels:
                lines.append(f"\n{rev_labels[pc]}:")
            w = fn(pc)
            words.append(w)
            lines.append(f"    {text:<30} # 0x{pc:04x}: 0x{w:08x}")
        return words, lines


def build_program() -> Asm:
    a = Asm()

    # Base addresses:
    #   sp = 0x00001000
    #   a0 = 0x10000000 (Feeder Activation Block RAM)
    #   a1 = 0x20000000 (Feeder Control / Result registers)
    #   a2 = 0x30000000 (UART TX registers)
    a.label("_start")
    a.lui("sp", 0x00001)
    a.lui("a0", 0x10000)
    a.lui("a1", 0x20000)
    a.lui("a2", 0x30000)

    # 0. Boot self-test of the external PSRAM (data/stack region at 0x0400+).
    #    Word write/read, then a byte write into the same word (partial-write
    #    path), then a byte read. Any mismatch prints 'X' forever.
    a.lui("t0", 0x12345)
    a.addi("t0", "t0", 0x678)      # t0 = 0x12345678
    a.sw("t0", -4, "sp")           # [0x0FFC] = 0x12345678
    a.lw("t1", -4, "sp")
    a.bne("t0", "t1", "ram_fail")
    a.addi("t2", "zero", 0xA5)
    a.sb("t2", -3, "sp")           # [0x0FFD] = 0xA5
    a.lui("t3", 0x1234A)
    a.addi("t3", "t3", 0x578)      # t3 = 0x1234A578
    a.lw("t1", -4, "sp")
    a.bne("t1", "t3", "ram_fail")
    a.lbu("t1", -3, "sp")
    a.bne("t1", "t2", "ram_fail")

    a.label("job_loop")
    # 1. Write 4096.0 (fp16 0x6C00) to BRAM[0]
    a.addi("t0", "zero", 0x6C0)
    a.slli("t0", "t0", 4)          # t0 = 0x6C00 (4096.0)
    a.sw("t0", 0, "a0")

    # 2. Write 1024 ones (fp16 0x3C00) to BRAM[1..1024]
    a.addi("t0", "zero", 0x3C0)
    a.slli("t0", "t0", 4)          # t0 = 0x3C00 (1.0)
    a.addi("t1", "a0", 4)          # ptr = &BRAM[1]
    a.addi("t2", "zero", 1024)     # count = 1024

    a.label("fill_ones")
    a.sw("t0", 0, "t1")
    a.addi("t1", "t1", 4)
    a.addi("t2", "t2", -1)
    a.bne("t2", "zero", "fill_ones")

    # 3. Zero the tail of the last 4-lane beat (BRAM[1025..1027])
    a.sw("zero", 0, "t1")
    a.sw("zero", 4, "t1")
    a.sw("zero", 8, "t1")

    # 4. Program length = 1025 and start bit = 1
    a.addi("t0", "zero", 1025)
    a.sw("t0", 0, "a1")            # REG_LEN = 1025
    a.addi("t0", "zero", 1)
    a.sw("t0", 4, "a1")            # REG_CTRL = 1 (start)

    # 5. Wait for mac_last (REG_STATUS bit 0 == 1)
    a.label("wait_mac_last")
    a.lw("t0", 8, "a1")
    a.andi("t0", "t0", 1)
    a.beq("t0", "zero", "wait_mac_last")

    # 6. Read mac_result from all 4 mac_engine tiles (0x2000_0010..0x2000_001C)
    a.lw("t0", 16, "a1")           # Tile 0 mac_result
    a.lw("t1", 20, "a1")           # Tile 1 mac_result
    a.lw("t2", 24, "a1")           # Tile 2 mac_result
    a.lw("t3", 28, "a1")           # Tile 3 mac_result
    a.and_("t0", "t0", "t1")
    a.and_("t0", "t0", "t2")
    a.and_("t0", "t0", "t3")

    # 7. Decode fp16 integer bits in t0 -> integer value in s0:
    #    exp = (t0 >> 10) & 0x1F; sig = 0x400 | (t0 & 0x3FF);
    #    val = (exp >= 25) ? (sig << (exp - 25)) : (sig >> (25 - exp))
    a.srli("t1", "t0", 10)
    a.andi("t1", "t1", 0x1F)
    a.andi("t2", "t0", 0x3FF)
    a.ori("t2", "t2", 0x400)
    a.addi("t3", "zero", 25)
    a.blt("t1", "t3", "fp16_shr")
    a.sub("t4", "t1", "t3")
    a.sll("s0", "t2", "t4")
    a.jal("zero", "fp16_decoded")

    a.label("fp16_shr")
    a.sub("t4", "t3", "t1")
    a.srl("s0", "t2", "t4")

    a.label("fp16_decoded")
    # 8. Convert integer s0 to decimal digits and print on UART
    a.addi("s1", "zero", 0)        # s1 = leading-zero suppression flag

    for idx, p10 in enumerate((10000, 1000, 100, 10, 1)):
        if p10 == 10000:
            a.lui("t1", 2)             # 2 * 4096 = 8192
            a.addi("t1", "t1", 1808)   # 8192 + 1808 = 10000
        else:
            a.addi("t1", "zero", p10)
        a.addi("t2", "zero", 0)        # digit = 0
        a.label(f"div_loop_{idx}")
        a.blt("s0", "t1", f"div_done_{idx}")
        a.sub("s0", "s0", "t1")
        a.addi("t2", "t2", 1)
        a.jal("zero", f"div_loop_{idx}")

        a.label(f"div_done_{idx}")
        if p10 != 1:
            a.or_("t3", "t2", "s1")
            a.beq("t3", "zero", f"skip_digit_{idx}")
            a.addi("s1", "zero", 1)
        a.addi("a3", "t2", 48)         # '0' + digit
        a.jal("ra", "uart_putc")
        if p10 != 1:
            a.label(f"skip_digit_{idx}")

    # Print "\r\n"
    a.addi("a3", "zero", 13)
    a.jal("ra", "uart_putc")
    a.addi("a3", "zero", 10)
    a.jal("ra", "uart_putc")

    # 9. Delay ~1s at 6.75 MHz on FPGA before re-running so serial monitor sees continuous periodic output
    a.lui("t0", 0x00200)           # ~2.1M iterations * 3 cycles ~= 6.3M cycles (~0.93s at 6.75 MHz)
    a.label("repeat_delay")
    a.addi("t0", "t0", -1)
    a.bne("t0", "zero", "repeat_delay")
    a.jal("zero", "job_loop")

    # Subroutine: uart_putc (sends byte in a3 to UART at a2)
    a.label("uart_putc")
    a.lw("t5", 4, "a2")            # REG_UART_STATUS (bit 0 = tx_busy)
    a.andi("t5", "t5", 1)
    a.bne("t5", "zero", "uart_putc")
    a.sw("a3", 0, "a2")            # REG_UART_DATA = a3
    a.jalr("zero", "ra", 0)

    # External RAM self-test failed: print 'X' forever.
    a.label("ram_fail")
    a.addi("a3", "zero", 88)       # 'X'
    a.jal("ra", "uart_putc")
    a.jal("zero", "ram_fail")

    return a


def main() -> None:
    root = Path(__file__).resolve().parent.parent
    fw_dir = root / "firmware"
    soc_dir = root / "rtl" / "soc"
    fw_dir.mkdir(parents=True, exist_ok=True)
    soc_dir.mkdir(parents=True, exist_ok=True)

    asm = build_program()
    words, asm_lines = asm.assemble()

    # 1. Write human-readable assembly listing
    (fw_dir / "firmware.S").write_text("\n".join(asm_lines) + "\n")

    # 2. Write hex image
    hex_lines = [f"{w:08x}" for w in words]
    (fw_dir / "prog.hex").write_text("\n".join(hex_lines) + "\n")

    # 3. Write the firmware ROM as synthesizable SystemVerilog. On the ASIC this
    #    becomes plain logic (a mask ROM); data and stack live in external PSRAM.
    mem_depth = 256
    assert len(words) <= mem_depth
    init_cases = "\n".join(f"            8'd{i}: rom_word = 32'h{w:08x};" for i, w in enumerate(words))
    sv_code = f"""// Auto-generated by firmware/build_firmware.py — do not edit by hand.
// Firmware ROM, 256 x 32. Read-only; RAM is external (see psram_ctrl.sv).
module ane_prog_mem (
    input  logic        clk,
    input  logic [7:0]  word_addr,
    output logic [31:0] rdata
);

    logic [31:0] rom_word;

    always_comb begin
        case (word_addr)
{init_cases}
            default: rom_word = 32'h0000_0013; // nop
        endcase
    end

    always_ff @(posedge clk) begin
        rdata <= rom_word;
    end

endmodule
"""
    (soc_dir / "ane_prog_mem.sv").write_text(sv_code)
    print(f"Built firmware: {len(words)} instructions ({len(words)*4} bytes)")


if __name__ == "__main__":
    main()
