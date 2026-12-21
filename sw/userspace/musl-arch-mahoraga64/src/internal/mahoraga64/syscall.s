	.text
	.global __mahoraga_syscall
	.type __mahoraga_syscall,@function
__mahoraga_syscall:
	csrr ra, 0x02
	mov a7, a0
	mov a0, a1
	mov a1, a2
	mov a2, a3
	mov a3, a4
	mov a4, a5
	mov a5, a6
	ecall
	ret
