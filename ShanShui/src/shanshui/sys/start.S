@ Process entry and the raw system call for static Kobo binaries.
@ Linux ARM EABI: syscall number in r7, arguments in r0-r6, "svc #0", result (or -errno) in r0.
@ The toolchain's own libgloss-linux puts the number in the svc immediate (old ABI); the Kobo kernel ignores that.

	.syntax unified
	.arm
	.text

@ The kernel starts us with sp -> argc, argv[0..argc-1], NULL, envp[], NULL.
	.global	_start
	.type	_start, %function
_start:
	mov	fp, #0
	mov	lr, #0
	mov	r0, sp
	bic	sp, sp, #7		@ AAPCS: 8-byte aligned stack
	bl	kobo_start		@ never returns
	b	.
	.size	_start, . - _start

@ long ksys(long nr, long a, long b, long c, long d, long e, long f)
	.global	ksys
	.type	ksys, %function
ksys:
	push	{r4, r5, r7, lr}
	mov	r7, r0
	mov	r0, r1
	mov	r1, r2
	mov	r2, r3
	ldr	r3, [sp, #16]
	ldr	r4, [sp, #20]
	ldr	r5, [sp, #24]
	svc	#0
	pop	{r4, r5, r7, pc}
	.size	ksys, . - ksys

	.section .note.GNU-stack, "", %progbits
