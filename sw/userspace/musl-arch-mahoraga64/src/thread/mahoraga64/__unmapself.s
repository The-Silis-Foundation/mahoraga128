	.text
	.global __unmapself
	.type __unmapself,@function
__unmapself:
	li a7, 215
	ecall
	li a0, 0
	li a7, 93
	ecall
	halt
