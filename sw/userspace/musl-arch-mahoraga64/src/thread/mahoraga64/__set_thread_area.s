	.text
	.global __set_thread_area
	.type __set_thread_area,@function
__set_thread_area:
	csrr ra, 0x02
	mov tp, a0
	li a0, 0
	ret
