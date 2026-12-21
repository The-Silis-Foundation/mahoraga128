	.text
	.global __cp_begin
	.hidden __cp_begin
	.global __cp_end
	.hidden __cp_end
	.global __cp_cancel
	.hidden __cp_cancel
	.global __syscall_cp_asm
	.hidden __syscall_cp_asm
	.type __syscall_cp_asm,@function
__syscall_cp_asm:
	csrr ra, 0x02
__cp_begin:
	mov a7, a1
	mov a0, a2
	mov a1, a3
	mov a2, a4
	mov a3, a5
	mov a4, a6
	mov a5, a7
	/* note: 6-arg syscall_cp needs stack arg; ok for all <=5-arg cp calls */
	ecall
__cp_end:
	ret
__cp_cancel:
	jump __cancel
