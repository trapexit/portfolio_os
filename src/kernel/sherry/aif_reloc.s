; Portfolio kernel AIF loader. The kernel cannot call OS_GetEnv before it boots.
; This is the SDT AIF self-relocator with the original Portfolio kernel's
; MOV r1,#0 environment instruction. Relocation and zero-init remain enabled.
        AREA AIF_RELOC, CODE, READONLY
        NOP
        SUB ip,lr,pc
        ADD ip,pc,ip
        SUB ip,ip,#12
        LDR r0,[pc,#-24]
        STR r0,[ip,#4]
        LDR r9,[ip,#44]
        CMP r9,#0
        BEQ relocate
        LDR r0,[ip,#32]
        ADD r9,r9,r0
        DCD &E3A11000
        ADR r2,relocations
scan
        LDR r0,[r2],#4
        CMN r0,#1
        BNE scan
        SUB r3,r1,r9
        SUBS r0,r3,r2
        BLE relocate
        BIC r0,r0,#15
        ADD r3,r2,r0
        SUB r8,pc,#4
copy_tail
        LDMDB r2!,{r4-r7}
        STMDB r3!,{r4-r7}
        CMP r2,r8
        BGT copy_tail
        ADD r4,pc,r0
        MOV pc,r4
copy_image
        LDMDB r2!,{r4-r7}
        STMDB r3!,{r4-r7}
        CMP r2,ip
        BGT copy_image
        ADD ip,ip,r0
        ADD lr,lr,r0
relocate
        LDR r1,[ip,#40]
        SUBS r1,ip,r1
        MOVEQ pc,lr
        STR ip,[ip,#40]
        ADR r2,relocations
next
        LDR r0,[r2],#4
        CMN r0,#1
        MOVEQ pc,lr
        LDR r3,[ip,r0]
        ADD r3,r3,r1
        STR r3,[ip,r0]
        B next
relocations
        END
