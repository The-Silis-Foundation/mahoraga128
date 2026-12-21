	.macro add_a0_t0 imm
	li t0, \imm
	bundle64 0x40280010c0000000	/* a0 -> ALU0.A */
	bundle64 0x4014001140000000	/* t0 -> ALU0.TRIG_ADD */
	nop
	bundle64 0x4000052040000000	/* ALU0.RES -> t0 */
	.endm

	.text
	.global __setjmp
	.global _setjmp
	.global setjmp
	.type __setjmp,@function
	.type _setjmp,@function
	.type setjmp,@function
__setjmp:
_setjmp:
setjmp:
	csrr ra, 0x02
	st_d a0, ra
	add_a0_t0 8;   st_d t0, sp
	add_a0_t0 16;  st_d t0, s0
	add_a0_t0 24;  st_d t0, s1
	add_a0_t0 32;  st_d t0, s2
	add_a0_t0 40;  st_d t0, s3
	add_a0_t0 48;  st_d t0, s4
	add_a0_t0 56;  st_d t0, s5
	add_a0_t0 64;  st_d t0, s6
	add_a0_t0 72;  st_d t0, s7
	add_a0_t0 80;  st_d t0, s8
	add_a0_t0 88;  st_d t0, s9
	add_a0_t0 96;  st_d t0, s10
	add_a0_t0 104; st_d t0, s11
	li a0, 0
	ret
