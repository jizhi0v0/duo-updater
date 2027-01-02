// Pin the spill offsets and the saved lookup result across compiler versions.
.text
.p2align 2
#ifdef __x86_64__
.globl _main
_main:
    pushq %rbx
#ifdef OWNER_PAIR
    pushq %r12
    subq $8, %rsp
#endif
    leaq Ltarget(%rip), %rdi
    movl $1, %esi
    callq _dlopen
    movq %rax, %rbx
#ifdef OWNER_PAIR
    leaq Lother(%rip), %rdi
    movl $1, %esi
    callq _dlopen
    movq %rax, %r12
#endif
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
#ifdef OWNER_PAIR
    jmp Ldone
#else
    popq %rbx
    retq
#endif
Lfallback:
#ifdef OTHER_OWNER
    movq %r12, %rdi
#else
    movq %rbx, %rdi
#endif
    leaq Lsecond(%rip), %rsi
    callq _dlsym
    testq %rax, %rax
    je Lfailed
    callq *%rax
#ifdef OWNER_PAIR
    jmp Ldone
#else
    popq %rbx
    retq
#endif
Lfailed:
    movl $6, %eax
#ifdef OWNER_PAIR
Ldone:
    addq $8, %rsp
    popq %r12
#endif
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
#ifdef OWNER_PAIR
    str x21, [sp, #24]
    adrp x0, Lother@PAGE
    add x0, x0, Lother@PAGEOFF
    mov w1, #1
    bl _dlopen
    mov x21, x0
    mov x0, x19
#elif defined(SPILL)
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
#elif defined(NOTES_FIRST) && !defined(MISSING_FIRST)
    str x0, [sp, #16]
    ldr x20, [sp, #16]
    adrp x1, Lsecond@PAGE
    cbz x20, Lfallback
    blr x20
#else
    mov x20, x0
    cbz x0, Lfallback
    blr x20
#endif
    b Ldone
Lfallback:
#ifdef OTHER_OWNER
    mov x0, x21
#else
    mov x0, x19
#endif
    adrp x1, Lsecond@PAGE
    add x1, x1, Lsecond@PAGEOFF
    bl _dlsym
    cbz x0, Lfailed
    blr x0
    b Ldone
Lfailed:
    mov w0, #6
Ldone:
#ifdef OWNER_PAIR
    ldr x21, [sp, #24]
#endif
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
#ifdef NOTES_FIRST
Ltarget: .asciz "../Frameworks/Renamed.framework/Renamed"
#ifdef MISSING_FIRST
Lentry: .asciz "NoSuchEntry"
#else
Lentry: .asciz "ShowNotes"
#endif
Lsecond: .asciz "ElectronMain"
#else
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
#ifdef OWNER_PAIR
Lother: .asciz "../Frameworks/libUnrelated.dylib"
#endif
#endif
