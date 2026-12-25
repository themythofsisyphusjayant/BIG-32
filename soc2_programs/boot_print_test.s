# Isolated print_hex test (Step 33 diagnostic): loaded by the
# bootloader like boot_pattern.s, but prints known values with
# markers instead of checking a payload. Expected UART:
#   A12345678B00000000C
# If only the first digit of each print_hex call appears
# (A1B0C), the print_hex loop exits early; if the full
# strings appear, the loop is fine and the earlier
# truncation was a UART-capture artifact of the long run.
start:
    li sp, 0x8000F000
    li a7, 1
    li a0, 0x41             # 'A'
    ecall
    li a0, 0x12345678
    jal ra, print_hex
    li a7, 1
    li a0, 0x42             # 'B'
    ecall
    li a0, 0
    jal ra, print_hex
    li a7, 1
    li a0, 0x43             # 'C'
    ecall
    li a7, 0x53525354
    li a6, 0
    li a0, 0
    li a1, 0
    ecall
spin:
    j spin

# print_hex: print a0 as 8 hex digits, most significant first.
# (Identical to the routine in soc2_programs/boot_pattern.s.)
print_hex:
    mv s2, a0
    li t2, 28
hex_loop:
    srl t0, s2, t2
    andi t0, t0, 0xF
    li t1, 10
    blt t0, t1, hex_digit
    addi t0, t0, 0x37       # 'A' - 10
    j hex_put
hex_digit:
    addi t0, t0, 0x30       # '0'
hex_put:
    mv a0, t0
    li a7, 1
    ecall
    addi t2, t2, -4
    bge t2, x0, hex_loop
    ret
