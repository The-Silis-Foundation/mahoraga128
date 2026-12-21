	.macro add_a0_t0 imm
	li t0, \imm
	bundle64 0x40280010c0000000	/* a0 -> ALU0.A */
	bundle64 0x4014001140000000	/* t0 -> ALU0.TRIG_ADD */
	nop
	bundle64 0x4000052040000000	/* ALU0.RES -> t0 */
	.endm

	.text
	.global _longjmp
	.global longjmp
	.type _longjmp,@function
	.type longjmp,@function
_longjmp:
longjmp:
	ld_d ra, a0
	add_a0_t0 8;   ld_d sp, t0
	add_a0_t0 16;  ld_d s0, t0
	add_a0_t0 24;  ld_d s1, t0
	add_a0_t0 32;  ld_d s2, t0
	add_a0_t0 40;  ld_d s3, t0
	add_a0_t0 48;  ld_d s4, t0
	add_a0_t0 56;  ld_d s5, t0
	add_a0_t0 64;  ld_d s6, t0
	add_a0_t0 72;  ld_d s7, t0
	add_a0_t0 80;  ld_d s8, t0
	add_a0_t0 88;  ld_d s9, t0
	add_a0_t0 96;  ld_d s10, t0
	add_a0_t0 104; ld_d s11, t0
	li t0, 0
	cmp_eq_b0 a1, t0
	mov a0, a1
	b0_jump 1f
	ret
1:
	li a0, 1
	ret
