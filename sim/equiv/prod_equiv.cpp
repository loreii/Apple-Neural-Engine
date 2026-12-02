// All 2^32 (x, w) fp16 pairs through m2_prod (new, defaults) and m2_prod_orig.
#include <cstdint>
#include <cstdio>
#include "Vprod_equiv.h"
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vprod_equiv dut;
    uint64_t n = 0, bad = 0;
    for (uint32_t x = 0; x <= 0xFFFF; x++) {
        dut.x = x;
        for (uint32_t w = 0; w <= 0xFFFF; w++) {
            dut.w = w;
            dut.eval();
            n++;
            if (dut.p_new != dut.p_orig || dut.inf_new != dut.inf_orig ||
                dut.neg_new != dut.neg_orig) {
                if (bad < 10)
                    std::printf("MISMATCH x=%04x w=%04x p %llx/%llx inf %d/%d neg %d/%d\n", x, w,
                                (unsigned long long)dut.p_new, (unsigned long long)dut.p_orig,
                                dut.inf_new, dut.inf_orig, dut.neg_new, dut.neg_orig);
                bad++;
            }
        }
    }
    std::printf("m2_prod: checked %llu input pairs, %llu mismatches\n",
                (unsigned long long)n, (unsigned long long)bad);
    return bad ? 1 : 0;
}
