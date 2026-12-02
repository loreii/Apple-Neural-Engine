// All 2^32 accumulator values (st = FIN) plus every st code on a value sweep,
// through m2_to_fp16 (new, defaults) and m2_to_fp16_orig.
#include <cstdint>
#include <cstdio>
#include "Vconv_equiv.h"
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vconv_equiv dut;
    uint64_t n = 0, bad = 0;
    auto check = [&](uint32_t acc, uint32_t st) {
        dut.acc = acc;
        dut.st = st;
        dut.eval();
        n++;
        if (dut.y_new != dut.y_orig) {
            if (bad < 10)
                std::printf("MISMATCH acc=%08x st=%u new=%04x orig=%04x\n", acc, st,
                            dut.y_new, dut.y_orig);
            bad++;
        }
    };
    uint32_t acc = 0;
    do { check(acc, 0); } while (++acc != 0);
    for (uint32_t st = 1; st < 4; st++)
        for (uint64_t a = 0; a <= 0xFFFFFFFFull; a += 65537) check((uint32_t)a, st);
    std::printf("m2_to_fp16: checked %llu inputs, %llu mismatches\n",
                (unsigned long long)n, (unsigned long long)bad);
    return bad ? 1 : 0;
}
