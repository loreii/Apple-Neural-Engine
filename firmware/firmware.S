
_start:
    lui   sp, 0x00001              # 0x0000: 0x00001137
    lui   a0, 0x10000              # 0x0004: 0x10000537
    lui   a1, 0x20000              # 0x0008: 0x200005b7
    lui   a2, 0x30000              # 0x000c: 0x30000637
    lui   t0, 0x12345              # 0x0010: 0x123452b7
    addi  t0, t0, 1656             # 0x0014: 0x67828293
    sw    t0, -4(sp)               # 0x0018: 0xfe512e23
    lw    t1, -4(sp)               # 0x001c: 0xffc12303
    bne   t0, t1, ram_fail         # 0x0020: 0x1c629663
    addi  t2, zero, 165            # 0x0024: 0x0a500393
    sb    t2, -3(sp)               # 0x0028: 0xfe710ea3
    lui   t3, 0x1234a              # 0x002c: 0x1234ae37
    addi  t3, t3, 1400             # 0x0030: 0x578e0e13
    lw    t1, -4(sp)               # 0x0034: 0xffc12303
    bne   t1, t3, ram_fail         # 0x0038: 0x1bc31a63
    lbu   t1, -3(sp)               # 0x003c: 0xffd14303
    bne   t1, t2, ram_fail         # 0x0040: 0x1a731663

job_loop:
    addi  t0, zero, 1728           # 0x0044: 0x6c000293
    slli  t0, t0, 4                # 0x0048: 0x00429293
    sw    t0, 0(a0)                # 0x004c: 0x00552023
    addi  t0, zero, 960            # 0x0050: 0x3c000293
    slli  t0, t0, 4                # 0x0054: 0x00429293
    addi  t1, a0, 4                # 0x0058: 0x00450313
    addi  t2, zero, 1024           # 0x005c: 0x40000393

fill_ones:
    sw    t0, 0(t1)                # 0x0060: 0x00532023
    addi  t1, t1, 4                # 0x0064: 0x00430313
    addi  t2, t2, -1               # 0x0068: 0xfff38393
    bne   t2, zero, fill_ones      # 0x006c: 0xfe039ae3
    sw    zero, 0(t1)              # 0x0070: 0x00032023
    sw    zero, 4(t1)              # 0x0074: 0x00032223
    sw    zero, 8(t1)              # 0x0078: 0x00032423
    addi  t0, zero, 1025           # 0x007c: 0x40100293
    sw    t0, 0(a1)                # 0x0080: 0x0055a023
    addi  t0, zero, 1              # 0x0084: 0x00100293
    sw    t0, 4(a1)                # 0x0088: 0x0055a223

wait_mac_last:
    lw    t0, 8(a1)                # 0x008c: 0x0085a283
    andi  t0, t0, 0x1              # 0x0090: 0x0012f293
    beq   t0, zero, wait_mac_last  # 0x0094: 0xfe028ce3
    lw    t0, 16(a1)               # 0x0098: 0x0105a283
    lw    t1, 20(a1)               # 0x009c: 0x0145a303
    lw    t2, 24(a1)               # 0x00a0: 0x0185a383
    lw    t3, 28(a1)               # 0x00a4: 0x01c5ae03
    and   t0, t0, t1               # 0x00a8: 0x0062f2b3
    and   t0, t0, t2               # 0x00ac: 0x0072f2b3
    and   t0, t0, t3               # 0x00b0: 0x01c2f2b3
    srli  t1, t0, 10               # 0x00b4: 0x00a2d313
    andi  t1, t1, 0x1f             # 0x00b8: 0x01f37313
    andi  t2, t0, 0x3ff            # 0x00bc: 0x3ff2f393
    ori   t2, t2, 0x400            # 0x00c0: 0x4003e393
    addi  t3, zero, 25             # 0x00c4: 0x01900e13
    blt   t1, t3, fp16_shr         # 0x00c8: 0x01c34863
    sub   t4, t1, t3               # 0x00cc: 0x41c30eb3
    sll   s0, t2, t4               # 0x00d0: 0x01d39433
    jal   zero, fp16_decoded       # 0x00d4: 0x00c0006f

fp16_shr:
    sub   t4, t3, t1               # 0x00d8: 0x406e0eb3
    srl   s0, t2, t4               # 0x00dc: 0x01d3d433

fp16_decoded:
    addi  s1, zero, 0              # 0x00e0: 0x00000493
    lui   t1, 0x00002              # 0x00e4: 0x00002337
    addi  t1, t1, 1808             # 0x00e8: 0x71030313
    addi  t2, zero, 0              # 0x00ec: 0x00000393

div_loop_0:
    blt   s0, t1, div_done_0       # 0x00f0: 0x00644863
    sub   s0, s0, t1               # 0x00f4: 0x40640433
    addi  t2, t2, 1                # 0x00f8: 0x00138393
    jal   zero, div_loop_0         # 0x00fc: 0xff5ff06f

div_done_0:
    or    t3, t2, s1               # 0x0100: 0x0093ee33
    beq   t3, zero, skip_digit_0   # 0x0104: 0x000e0863
    addi  s1, zero, 1              # 0x0108: 0x00100493
    addi  a3, t2, 48               # 0x010c: 0x03038693
    jal   ra, uart_putc            # 0x0110: 0x0c8000ef

skip_digit_0:
    addi  t1, zero, 1000           # 0x0114: 0x3e800313
    addi  t2, zero, 0              # 0x0118: 0x00000393

div_loop_1:
    blt   s0, t1, div_done_1       # 0x011c: 0x00644863
    sub   s0, s0, t1               # 0x0120: 0x40640433
    addi  t2, t2, 1                # 0x0124: 0x00138393
    jal   zero, div_loop_1         # 0x0128: 0xff5ff06f

div_done_1:
    or    t3, t2, s1               # 0x012c: 0x0093ee33
    beq   t3, zero, skip_digit_1   # 0x0130: 0x000e0863
    addi  s1, zero, 1              # 0x0134: 0x00100493
    addi  a3, t2, 48               # 0x0138: 0x03038693
    jal   ra, uart_putc            # 0x013c: 0x09c000ef

skip_digit_1:
    addi  t1, zero, 100            # 0x0140: 0x06400313
    addi  t2, zero, 0              # 0x0144: 0x00000393

div_loop_2:
    blt   s0, t1, div_done_2       # 0x0148: 0x00644863
    sub   s0, s0, t1               # 0x014c: 0x40640433
    addi  t2, t2, 1                # 0x0150: 0x00138393
    jal   zero, div_loop_2         # 0x0154: 0xff5ff06f

div_done_2:
    or    t3, t2, s1               # 0x0158: 0x0093ee33
    beq   t3, zero, skip_digit_2   # 0x015c: 0x000e0863
    addi  s1, zero, 1              # 0x0160: 0x00100493
    addi  a3, t2, 48               # 0x0164: 0x03038693
    jal   ra, uart_putc            # 0x0168: 0x070000ef

skip_digit_2:
    addi  t1, zero, 10             # 0x016c: 0x00a00313
    addi  t2, zero, 0              # 0x0170: 0x00000393

div_loop_3:
    blt   s0, t1, div_done_3       # 0x0174: 0x00644863
    sub   s0, s0, t1               # 0x0178: 0x40640433
    addi  t2, t2, 1                # 0x017c: 0x00138393
    jal   zero, div_loop_3         # 0x0180: 0xff5ff06f

div_done_3:
    or    t3, t2, s1               # 0x0184: 0x0093ee33
    beq   t3, zero, skip_digit_3   # 0x0188: 0x000e0863
    addi  s1, zero, 1              # 0x018c: 0x00100493
    addi  a3, t2, 48               # 0x0190: 0x03038693
    jal   ra, uart_putc            # 0x0194: 0x044000ef

skip_digit_3:
    addi  t1, zero, 1              # 0x0198: 0x00100313
    addi  t2, zero, 0              # 0x019c: 0x00000393

div_loop_4:
    blt   s0, t1, div_done_4       # 0x01a0: 0x00644863
    sub   s0, s0, t1               # 0x01a4: 0x40640433
    addi  t2, t2, 1                # 0x01a8: 0x00138393
    jal   zero, div_loop_4         # 0x01ac: 0xff5ff06f

div_done_4:
    addi  a3, t2, 48               # 0x01b0: 0x03038693
    jal   ra, uart_putc            # 0x01b4: 0x024000ef
    addi  a3, zero, 13             # 0x01b8: 0x00d00693
    jal   ra, uart_putc            # 0x01bc: 0x01c000ef
    addi  a3, zero, 10             # 0x01c0: 0x00a00693
    jal   ra, uart_putc            # 0x01c4: 0x014000ef
    lui   t0, 0x00200              # 0x01c8: 0x002002b7

repeat_delay:
    addi  t0, t0, -1               # 0x01cc: 0xfff28293
    bne   t0, zero, repeat_delay   # 0x01d0: 0xfe029ee3
    jal   zero, job_loop           # 0x01d4: 0xe71ff06f

uart_putc:
    lw    t5, 4(a2)                # 0x01d8: 0x00462f03
    andi  t5, t5, 0x1              # 0x01dc: 0x001f7f13
    bne   t5, zero, uart_putc      # 0x01e0: 0xfe0f1ce3
    sw    a3, 0(a2)                # 0x01e4: 0x00d62023
    jalr  zero, 0(ra)              # 0x01e8: 0x00008067

ram_fail:
    addi  a3, zero, 88             # 0x01ec: 0x05800693
    jal   ra, uart_putc            # 0x01f0: 0xfe9ff0ef
    jal   zero, ram_fail           # 0x01f4: 0xff9ff06f
