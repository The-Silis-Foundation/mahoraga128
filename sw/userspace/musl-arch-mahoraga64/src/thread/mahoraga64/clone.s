	.text
	.global __clone
	.hidden __clone
	.type __clone,@function
__clone:
	csrr ra, 0x02
	/* int __clone(func, stack, flags, arg, ptid, tls, ctid) */
	mov t2, a0	/* fn */
	mov t3, a3	/* arg */
	mov a0, a2	/* flags */
	mov a2, a4	/* ptid */
	mov a3, a5	/* tls */
	mov a4, a6	/* ctid */
	li a7, 220	/* __NR_clone */
	ecall
	li t0, 0
	cmp_eq_b0 a0, t0
	li t0, %lo32(1f)
	b0_jmp_reg t0
	ret
1:
	mov a0, t3
	call t2
	li a7, 93
	ecall
	halt
