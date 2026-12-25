# Boot pattern check (S-mode, bare, Step 33): loaded by the
# bootloader from the image payload (sector 1 onward) into RAM
# at the header's load address, entered with a0=hartid,
# a1=DTB address. Proves the sector loop worked by checking
# every payload word after the first sector against its
# expected value (payload word j has value j, j = word index
# from the load base) and printing 'L' + 'O' + 'K', then 'P'
# (pass) or 'F' (fail), then the fail count (8 hex digits)
# and the first mismatch byte offset (8 hex digits, FFFFFFFF
# if none), then shutting down via SRST. s0 = fail count at
# halt. The header the bootloader read is at 0x80007000:
# word 1 = payload length, word 2 = load address. The first
# payload sector (j = 0..127) is this program; the check
# starts at j = 128. No absolute code addresses: only
# PC-relative branches/jumps and the fixed RAM addresses
# (header buffer, UART via SBI) are used, so the program
# runs at any load address.
start:
    li sp, 0x8000F000
    li s0, 0
    li s1, -1
    la t0, trap_fail
    csrw stvec, t0
    li a7, 1
    li a0, 0x4C
    ecall
    li a7, 1
    li a0, 0x4F
    ecall
    li a7, 1
    li a0, 0x4B
    ecall
    # load header fields: length, dest
    li t0, 0x80007000
    lw t1, 4(t0)
    lw t2, 8(t0)
    add t3, t2, t1          # end = dest + length
    addi t4, t2, 512        # ptr = dest + 512 (skip program sector)
    li t5, 128              # expected = word index 128
check_loop:
    bgeu t4, t3, check_done
    lw t0, 0(t4)
    beq t0, t5, check_next
    addi s0, s0, 1
    li t6, -1
    bne s1, t6, check_next
    sub s1, t4, t2          # first mismatch byte offset from dest
check_next:
    addi t4, t4, 4
    addi t5, t5, 1
    j check_loop
check_done:
    li a7, 1
    beq s0, x0, print_pass
    li a0, 0x46             # 'F'
    ecall
    j print_count
print_pass:
    li a0, 0x50             # 'P'
    ecall
print_count:
    mv a0, s0
    jal ra, print_hex
    mv a0, s1
    jal ra, print_hex
    li a7, 0x53525354
    li a6, 0
    li a0, 0
    li a1, 0
    ecall
    addi s0, s0, 1
spin:
    j spin
trap_fail:
    addi s0, s0, 1
    li a7, 0x53525354
    li a6, 0
    li a0, 0
    li a1, 0
    ecall
    j spin

# print_hex: print a0 as 8 hex digits, most significant first.
# Uses s2 (saved value), t0 (digit), t1, t2 (shift). The SBI
# handler preserves t0-t6 and s2 across the putchar ecall.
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
