// Drives all 2^32 (a, b) pairs through both adders and counts mismatches.
#include <cstdint>
#include <cstdio>
#include "Vadder_equiv.h"
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vadder_equiv dut;
    uint64_t checked = 0, mismatches = 0;
    for (uint32_t a = 0; a <= 0xFFFF; a++) {
        dut.a = a;
        for (uint32_t b = 0; b <= 0xFFFF; b++) {
            dut.b = b;
            dut.eval();
            checked++;
            if (dut.y_new != dut.y_orig) {
                if (mismatches < 10)
                    std::printf("MISMATCH a=%04x b=%04x new=%04x orig=%04x\n",
                                a, b, dut.y_new, dut.y_orig);
                mismatches++;
            }
        }
        if ((a & 0x0FFF) == 0x0FFF)
            std::fprintf(stderr, "  a up to 0x%04x done\n", a);
    }
    std::printf("checked %llu input pairs, %llu mismatches\n",
                (unsigned long long)checked, (unsigned long long)mismatches);
    return mismatches ? 1 : 0;
}
