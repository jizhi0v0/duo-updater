// Pin the spill offsets and the saved lookup result across compiler versions.
.text
.p2align 2
#ifdef __x86_64__
.globl _main
_main:
    pushq %rbx
    leaq Ltarget(%rip), %rdi
    movl $1, %esi
    callq _dlopen
    movq %rax, %rbx
    movq %rbx, %rdi
    leaq Lentry(%rip), %rsi
    callq _dlsym
    testq %rax, %rax
#ifdef SKIP_FALLBACK
    je Lfailed
#else
    je Lfallback
#endif
    callq *%rax
    popq %rbx
    retq
Lfallback:
    movq %rbx, %rdi
    leaq Lsecond(%rip), %rsi
    callq _dlsym
    testq %rax, %rax
    je Lfailed
    callq *%rax
    popq %rbx
    retq
Lfailed:
    movl $6, %eax
    popq %rbx
    retq
#else
#ifdef STRING_LAYOUT
// Pin the alternate MI spelling of libc++'s heap/inline selection.
// main owns the live string. Read a stack copy of its representation.
.globl _loadString
_loadString:
    sub sp, sp, #64
    stp x29, x30, [sp, #48]
    add x29, sp, #48
    stp x19, x20, [sp]
    ldp x8, x9, [x0]
    ldr x10, [x0, #16]
    stp x8, x9, [sp, #16]
    str x10, [sp, #32]
    ldrsb w8, [sp, #39]
    ldr x9, [sp, #16]
    cmp w8, #0
    add x8, sp, #16
    csel x0, x9, x8, mi
#else
.globl _main
_main:
    sub sp, sp, #48
    stp x29, x30, [sp, #32]
    add x29, sp, #32
    stp x19, x20, [sp]
    adrp x0, Ltarget@PAGE
    add x0, x0, Ltarget@PAGEOFF
#endif
    mov w1, #1
    bl _dlopen
    mov x19, x0
#ifdef SPILL
    str x0, [sp, #16]
    adrp x0, Lother@PAGE
    add x0, x0, Lother@PAGEOFF
    mov w1, #1
    bl _dlopen
#ifdef ADJACENT
    stur x0, [x29, #-8]     // sp + 24, preserves the framework handle
#else
    stur x0, [x29, #-16]    // sp + 16, replaces the framework handle
#endif
    ldr x0, [sp, #16]
    mov x19, x0
#endif
    adrp x1, Lentry@PAGE
    add x1, x1, Lentry@PAGEOFF
    bl _dlsym
#ifdef SPILL
    cbz x0, Lfallback
    blr x0
#else
    mov x20, x0
    cbz x0, Lfallback
    blr x20
#endif
    b Ldone
Lfallback:
    mov x0, x19
    adrp x1, Lsecond@PAGE
    add x1, x1, Lsecond@PAGEOFF
    bl _dlsym
    cbz x0, Lfailed
    blr x0
    b Ldone
Lfailed:
    mov w0, #6
Ldone:
    ldp x19, x20, [sp]
#ifdef STRING_LAYOUT
    ldp x29, x30, [sp, #48]
    add sp, sp, #64
#else
    ldp x29, x30, [sp, #32]
    add sp, sp, #48
#endif
    ret
#endif

.section __TEXT,__cstring,cstring_literals
Lentry: .asciz "ElectronMain"
#ifdef STRING_LAYOUT
Lsecond: .asciz "ShowNotes"
#elif defined(SPILL)
Ltarget: .asciz "../Frameworks/Renamed.framework/Renamed"
Lother: .asciz "../Frameworks/libUnrelated.dylib"
Lsecond: .asciz "ShowNotes"
#else
Ltarget: .asciz "../Frameworks/Chromium Embedded Framework.framework/Chromium Embedded Framework"
Lsecond: .asciz "ChromeMain"
#endif
