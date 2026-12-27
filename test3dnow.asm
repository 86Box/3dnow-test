; =============================================================================
; test3dnow.asm - Bootable 3DNow! & Enhanced 3DNow! (3DNow!+) Test Suite
; Loaded by boot.asm at 0000:8000 (16-bit Real Mode)
;
; Features:
;   - CPUID vendor, brand string, and MMX / 3DNow! / 3DNow!+ detection
;   - VGA color text output (BIOS INT 10h) mirrored to COM1 (0x3F8)
;   - Protected INT 6 (#UD) and INT 7 (#NM) exception recovery
;   - Comprehensive tests for all 24 Base 3DNow! instructions, all 8 MMX
;     registers, 16-bit & 32-bit addressing modes, x87 tag state, CR0.TS #NM,
;     and all 5 Enhanced 3DNow! (3DNow!+) instructions.
; =============================================================================
bits 16
org 0x8000

; =============================================================================
; IEEE-754 Single-Precision Float Constants
; =============================================================================
%define F_PZERO     0x00000000  ; +0.0
%define F_NZERO     0x80000000  ; -0.0
%define F_PMAXNORM  0x7F7FFFFF  ; +max normal
%define F_NMAXNORM  0xFF7FFFFF  ; -max normal
%define F_0_125     0x3E000000  ;  0.125
%define F_0_25      0x3E800000  ;  0.25
%define F_N0_25     0xBE800000  ; -0.25
%define F_0_5       0x3F000000  ;  0.5
%define F_N0_5      0xBF000000  ; -0.5
%define F_1_0       0x3F800000  ;  1.0
%define F_N1_0      0xBF800000  ; -1.0
%define F_1_5       0x3FC00000  ;  1.5
%define F_N1_5      0xBFC00000  ; -1.5
%define F_2_0       0x40000000  ;  2.0
%define F_N2_0      0xC0000000  ; -2.0
%define F_2_5       0x40200000  ;  2.5
%define F_N2_5      0xC0200000  ; -2.5
%define F_3_0       0x40400000  ;  3.0
%define F_N3_0      0xC0400000  ; -3.0
%define F_3_25      0x40500000  ;  3.25
%define F_N3_25     0xC0500000  ; -3.25
%define F_3_5       0x40600000  ;  3.5
%define F_3_9       0x4079999A  ;  3.9
%define F_N3_9      0xC079999A  ; -3.9
%define F_4_0       0x40800000  ;  4.0
%define F_N4_0      0xC0800000  ; -4.0
%define F_5_0       0x40A00000  ;  5.0
%define F_N5_0      0xC0A00000  ; -5.0
%define F_6_0       0x40C00000  ;  6.0
%define F_6_25      0x40C80000  ;  6.25
%define F_6_5       0x40D00000  ;  6.5
%define F_7_0       0x40E00000  ;  7.0
%define F_8_0       0x41000000  ;  8.0
%define F_9_0       0x41100000  ;  9.0
%define F_10_0      0x41200000  ;  10.0
%define F_N10_0     0xC1200000  ; -10.0
%define F_12_0      0x41400000  ;  12.0
%define F_42_0      0x42280000  ;  42.0
%define F_32767     0x46FFFE00  ;  32767.0
%define F_N32768    0xC7000000  ; -32768.0
%define F_100000    0x47C35000  ;  100000.0
%define F_N100000   0xC7C35000  ; -100000.0
%define F_16777215  0x4B7FFFFF  ;  16777215.0
%define F_N2G       0xCF000000  ; -2147483648.0
%define F_3E9       0x4F32D05E  ;  3.0e9
%define F_N3E9      0xCF32D05E  ; -3.0e9
%define F_RCP_3     0x3EAAAAAB  ;  1/3
%define F_NRCP_3    0xBEAAAAAB  ; -1/3
%define F_RCP_7     0x3E124925  ;  1/7
%define F_RSQ_2     0x3F3504F3  ;  1/sqrt(2)
%define F_RSQ_3     0x3F13CD3A  ;  1/sqrt(3)
%define F_RSQ_5     0x3EE4F92E  ;  1/sqrt(5)

; VGA text color attributes
%define ATTR_NORMAL  0x07
%define ATTR_BRIGHT  0x0F
%define ATTR_CYAN    0x0B
%define ATTR_GREEN   0x0A
%define ATTR_RED     0x0C
%define ATTR_YELLOW  0x0E
%define FAIL_LOG_MAX 2048

; =============================================================================
; Helper Macros
; =============================================================================
%macro GUARD_BEGIN 1
    mov byte [fault_code], 0
    mov word [fault_resume_ip], %1
%endmacro

%macro GUARD_END 0
    mov word [fault_resume_ip], 0
%endmacro

%macro GROUP_START 1
    mov si, %1
    call group_begin
%endmacro

%macro GROUP_DONE 0
    call group_end
%endmacro

%macro CHECK_Q 3
    ; %1 = name_label, %2 = expected_lo, %3 = expected_hi
    mov si, %1
    mov eax, %2
    mov edx, %3
    call check_qword
%endmacro

%macro CHECK_BCAST_APPROX 3
    ; %1 = name_label, %2 = expected_f32, %3 = max_ulps
    mov si, %1
    mov eax, %2
    mov ecx, %3
    call check_approx_broadcast
%endmacro

; =============================================================================
; Entry Point
; =============================================================================
start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    mov [boot_drive], dl
    call serial_init
    call install_isr

    mov byte [force_all], 0

main_run:
    ; Clear screen (80x25 text mode)
    mov ax, 0x0003
    int 0x10

    ; Reset counters and failure log
    xor ax, ax
    mov [groups_total], ax
    mov [groups_passed], ax
    mov [groups_failed], ax
    mov [groups_skipped], ax
    mov [sub_total], ax
    mov [sub_passed], ax
    mov [sub_failed], ax
    mov [grid_col], al
    mov word [fail_log_pos], 0

    ; Header
    mov bl, ATTR_CYAN
    mov si, str_banner
    call print_str_attr

    ; Detect CPU & features
    call detect_cpu
    call print_cpu_info

    cmp byte [has_cpuid], 0
    je .after_tests

    ; Ensure CR0.EM=0 and CR0.TS=0 while saving original CR0
    mov eax, cr0
    mov [saved_cr0], eax
    and eax, 0xFFFFFFF3                 ; Clear EM (bit 2) and TS (bit 3)
    mov cr0, eax

    ; -------------------------------------------------------------------------
    ; Section 1: Base 3DNow! Tests
    ; -------------------------------------------------------------------------
    mov bl, ATTR_BRIGHT
    mov si, str_sec_base
    call print_str_attr
    mov byte [grid_col], 0

    mov al, [has_3dnow]
    or al, [force_all]
    test al, al
    jnz .run_base
    call skip_base_groups
    jmp .sec_ext

.run_base:
    call test_femms
    call test_prefetch
    call test_pavgusb
    call test_pmulhrw
    call test_pi2fd
    call test_pf2id
    call test_pfadd
    call test_pfsub
    call test_pfsubr
    call test_pfmul
    call test_pfacc
    call test_pfcmpeq
    call test_pfcmpge
    call test_pfcmpgt
    call test_pfmin
    call test_pfmax
    call test_pfrcp
    call test_pfrcpit
    call test_pfrsqrt
    call test_pfrsqit
    call test_allregs
    call test_addrmode
    call test_x87state
    call test_cr0_ts

    ; Clean up MMX state after base tests
    GUARD_BEGIN .after_base_femms
    femms
.after_base_femms:
    GUARD_END

    ; -------------------------------------------------------------------------
    ; Section 2: Enhanced 3DNow! (3DNow!+) Tests
    ; -------------------------------------------------------------------------
.sec_ext:
    call grid_newline
    mov bl, ATTR_BRIGHT
    mov si, str_sec_ext
    call print_str_attr
    mov byte [grid_col], 0

    mov al, [has_3dnowext]
    or al, [force_all]
    test al, al
    jnz .run_ext
    call skip_ext_groups
    jmp .restore_cr0

.run_ext:
    call test_pi2fw
    call test_pf2iw
    call test_pfnacc
    call test_pfpnacc
    call test_pswapd

    GUARD_BEGIN .after_ext_femms
    femms
.after_ext_femms:
    GUARD_END

.restore_cr0:
    mov eax, [saved_cr0]
    and eax, 0xFFFFFFF7                 ; Leave TS clear
    mov cr0, eax

.after_tests:
    call grid_newline
    call print_summary
    call print_fail_log

    ; Print completion marker and interactive prompt
    mov bl, ATTR_NORMAL
    mov si, str_done_prompt
    call print_str_attr

.wait_key:
    xor ah, ah
    int 0x16
    cmp al, 'r'
    je .do_rerun
    cmp al, 'R'
    je .do_rerun
    cmp al, 'f'
    je .do_force
    cmp al, 'F'
    je .do_force
    jmp .wait_key

.do_rerun:
    mov byte [force_all], 0
    jmp main_run

.do_force:
    mov byte [force_all], 1
    jmp main_run

; =============================================================================
; Interrupt Service Routines: INT 6 (#UD) and INT 7 (#NM)
; =============================================================================
install_isr:
    cli
    mov eax, [6 * 4]
    mov [old_int6], eax
    mov eax, [7 * 4]
    mov [old_int7], eax

    mov word [6 * 4], isr_ud
    mov word [6 * 4 + 2], 0x0000
    mov word [7 * 4], isr_nm
    mov word [7 * 4 + 2], 0x0000
    sti
    ret

isr_ud:
    push bp
    mov bp, sp
    push ax
    mov byte [cs:fault_code], 6
    mov ax, [cs:fault_resume_ip]
    test ax, ax
    jz .ud_halt
    mov [bp + 2], ax                    ; Overwrite saved IP
    pop ax
    pop bp
    iret
.ud_halt:
    cli
    hlt
    jmp .ud_halt

isr_nm:
    push bp
    mov bp, sp
    push ax
    clts                                ; Clear CR0.TS to prevent re-fault
    mov byte [cs:fault_code], 7
    mov ax, [cs:fault_resume_ip]
    test ax, ax
    jz .nm_done
    mov [bp + 2], ax                    ; Overwrite saved IP
.nm_done:
    pop ax
    pop bp
    iret

; =============================================================================
; CPUID Detection
; =============================================================================
detect_cpu:
    mov byte [has_cpuid], 0
    mov byte [has_mmx], 0
    mov byte [has_3dnow], 0
    mov byte [has_3dnowext], 0
    mov byte [has_mmxext], 0
    mov byte [has_prefetch], 0
    mov byte [cpu_brand], 0

    ; Test EFLAGS bit 21 (ID) toggleability
    pushfd
    pop eax
    mov ecx, eax
    xor eax, 0x00200000
    push eax
    popfd
    pushfd
    pop eax
    push ecx
    popfd
    xor eax, ecx
    test eax, 0x00200000
    jz .no_cpuid
    mov byte [has_cpuid], 1

    ; Leaf 0: Vendor string
    xor eax, eax
    cpuid
    mov [cpu_vendor + 0], ebx
    mov [cpu_vendor + 4], edx
    mov [cpu_vendor + 8], ecx
    mov byte [cpu_vendor + 12], 0

    ; Leaf 1: Standard features
    mov eax, 1
    cpuid
    test edx, (1 << 23)
    jz .check_ext
    mov byte [has_mmx], 1

.check_ext:
    ; Extended leaf 0x80000000
    mov eax, 0x80000000
    cpuid
    mov [max_ext_leaf], eax
    cmp eax, 0x80000001
    jb .done

    ; Extended leaf 0x80000001
    mov eax, 0x80000001
    cpuid
    test edx, (1 << 31)
    jz .no_3dnow
    mov byte [has_3dnow], 1
.no_3dnow:
    test edx, (1 << 30)
    jz .no_3dnowext
    mov byte [has_3dnowext], 1
.no_3dnowext:
    test edx, (1 << 22)
    jz .no_mmxext
    mov byte [has_mmxext], 1
.no_mmxext:
    test ecx, (1 << 8)
    jz .check_brand
    mov byte [has_prefetch], 1

.check_brand:
    cmp dword [max_ext_leaf], 0x80000004
    jb .done
    mov di, cpu_brand
    mov esi, 0x80000002
.brand_loop:
    mov eax, esi
    cpuid
    mov [di + 0], eax
    mov [di + 4], ebx
    mov [di + 8], ecx
    mov [di + 12], edx
    add di, 16
    inc esi
    cmp esi, 0x80000005
    jb .brand_loop
    mov byte [di], 0

.done:
    ret
.no_cpuid:
    ret

print_cpu_info:
    cmp byte [has_cpuid], 0
    jne .have_cpuid
    mov bl, ATTR_RED
    mov si, str_no_cpuid
    call print_str_attr
    ret

.have_cpuid:
    mov bl, ATTR_NORMAL
    mov si, str_cpu_pfx
    call print_str_attr
    mov bl, ATTR_BRIGHT
    mov si, cpu_vendor
    call print_str_attr

    mov bl, ATTR_NORMAL
    mov si, str_feat_mmx
    call print_str_attr
    mov al, [has_mmx]
    call print_yn

    mov si, str_feat_3dn
    call print_str_attr
    mov al, [has_3dnow]
    call print_yn

    mov si, str_feat_3dne
    call print_str_attr
    mov al, [has_3dnowext]
    call print_yn

    mov si, str_feat_mmxe
    call print_str_attr
    mov al, [has_mmxext]
    call print_yn

    mov si, str_feat_prf
    call print_str_attr
    mov al, [has_prefetch]
    call print_yn

    call print_crlf

    ; Print brand string if present (skip leading spaces)
    cmp byte [cpu_brand], 0
    je .done
    mov si, cpu_brand
.skip_sp:
    cmp byte [si], ' '
    jne .print_brand
    inc si
    jmp .skip_sp
.print_brand:
    cmp byte [si], 0
    je .done
    mov bl, ATTR_NORMAL
    push si
    mov si, str_brand_pfx
    call print_str_attr
    pop si
    mov bl, ATTR_BRIGHT
    call print_str_attr
    call print_crlf
.done:
    ret

print_yn:
    push bx
    test al, al
    jz .no
    mov bl, ATTR_GREEN
    mov al, 'Y'
    call putchar_attr
    pop bx
    ret
.no:
    mov bl, ATTR_YELLOW
    mov al, 'N'
    call putchar_attr
    pop bx
    ret

; =============================================================================
; Skip Helpers (when CPUID does not report 3DNow! or 3DNow!+)
; =============================================================================
skip_base_groups:
    mov si, base_name_table
.loop:
    mov ax, [si]
    test ax, ax
    jz .done
    push si
    mov si, ax
    call group_skip
    pop si
    add si, 2
    jmp .loop
.done:
    ret

skip_ext_groups:
    mov si, ext_name_table
.loop:
    mov ax, [si]
    test ax, ax
    jz .done
    push si
    mov si, ax
    call group_skip
    pop si
    add si, 2
    jmp .loop
.done:
    ret

; =============================================================================
; Group & Subtest Reporting Infrastructure
; =============================================================================
group_begin:
    mov [cur_group_name], si
    mov word [cur_group_fails], 0
    inc word [groups_total]
    ret

group_end:
    cmp word [cur_group_fails], 0
    jne .failed
    inc word [groups_passed]
    mov si, [cur_group_name]
    mov di, str_tag_ok
    mov bl, ATTR_GREEN
    call grid_print_cell
    ret
.failed:
    inc word [groups_failed]
    mov si, [cur_group_name]
    mov di, str_tag_fail
    mov bl, ATTR_RED
    call grid_print_cell
    ret

group_skip:
    inc word [groups_total]
    inc word [groups_skipped]
    mov di, str_tag_skip
    mov bl, ATTR_YELLOW
    call grid_print_cell
    ret

; Prints a 19-char grid cell: "<name padded to 10><tag> " (4 columns = 76 chars)
; SI = group name, DI = status tag string, BL = tag color attr
grid_print_cell:
    push ax
    push bx
    push cx
    push dx
    push si
    push di

    ; Print group name in normal color, count chars
    mov cx, 0
    push bx
    mov bl, ATTR_NORMAL
.name_loop:
    lodsb
    test al, al
    jz .pad_name
    call putchar_attr
    inc cx
    jmp .name_loop
.pad_name:
    cmp cx, 9
    jae .print_tag
    mov al, ' '
    call putchar_attr
    inc cx
    jmp .pad_name

.print_tag:
    pop bx                              ; Restore tag color attr
    mov si, di
.tag_loop:
    lodsb
    test al, al
    jz .pad_cell
    call putchar_attr
    inc cx
    jmp .tag_loop

.pad_cell:
    mov bl, ATTR_NORMAL
.cell_sp:
    cmp cx, 19
    jae .cell_done
    mov al, ' '
    call putchar_attr
    inc cx
    jmp .cell_sp

.cell_done:
    inc byte [grid_col]
    cmp byte [grid_col], 4
    jb .ret
    mov byte [grid_col], 0
    call print_crlf
.ret:
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

grid_newline:
    cmp byte [grid_col], 0
    je .done
    mov byte [grid_col], 0
    call print_crlf
.done:
    ret

; -----------------------------------------------------------------------------
; check_qword:
;   SI  = subtest name
;   EAX = expected low dword
;   EDX = expected high dword
;   Compares against [res_buf+0], [res_buf+4] and verifies fault_code == 0.
; -----------------------------------------------------------------------------
check_qword:
    inc word [sub_total]
    cmp byte [fault_code], 0
    jne .fault_fail
    cmp [res_buf + 0], eax
    jne .val_fail
    cmp [res_buf + 4], edx
    jne .val_fail
    inc word [sub_passed]
    ret

.fault_fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    call log_fault_failure
    ret

.val_fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    ; Save expected EAX(lo), EDX(hi)
    call log_qword_failure
    ret

; -----------------------------------------------------------------------------
; check_approx_broadcast:
;   SI  = subtest name
;   EAX = expected 32-bit float bit pattern
;   ECX = max allowed ULP distance
;   Verifies fault_code == 0, res_buf[0] == res_buf[4], and ULP(res_buf[0], EAX) <= ECX.
; -----------------------------------------------------------------------------
check_approx_broadcast:
    inc word [sub_total]
    cmp byte [fault_code], 0
    jne .fault_fail

    mov ebx, [res_buf + 0]
    cmp ebx, [res_buf + 4]              ; Both lanes must be equal
    jne .val_fail

    ; Reject Inf/NaN when expected is finite
    mov edi, ebx
    and edi, 0x7F800000
    cmp edi, 0x7F800000
    je .val_fail

    ; Check matching sign bit
    mov edx, eax
    xor edx, ebx
    test edx, 0x80000000
    jnz .val_fail

    ; Compute |mag(eax) - mag(ebx)|
    mov edx, eax
    and edx, 0x7FFFFFFF
    mov edi, ebx
    and edi, 0x7FFFFFFF
    sub edx, edi
    jns .pos
    neg edx
.pos:
    cmp edx, ecx
    ja .val_fail

    inc word [sub_passed]
    ret

.fault_fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    call log_fault_failure
    ret

.val_fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    mov edx, eax                        ; Expected in both lanes
    call log_qword_failure
    ret

; -----------------------------------------------------------------------------
; check_no_fault: SI = subtest name
; -----------------------------------------------------------------------------
check_no_fault:
    inc word [sub_total]
    cmp byte [fault_code], 0
    jne .fail
    inc word [sub_passed]
    ret
.fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    call log_fault_failure
    ret

; -----------------------------------------------------------------------------
; check_fault_eq: SI = subtest name, AL = expected fault code
; -----------------------------------------------------------------------------
check_fault_eq:
    inc word [sub_total]
    cmp [fault_code], al
    jne .fail
    inc word [sub_passed]
    ret
.fail:
    inc word [sub_failed]
    inc word [cur_group_fails]
    push ax
    call log_str_si
    mov si, str_log_exp_flt
    call log_str_si
    pop ax
    movzx eax, al
    call log_hex8
    mov si, str_log_got_flt
    call log_str_si
    movzx eax, byte [fault_code]
    call log_hex8
    call log_crlf
    ret

; -----------------------------------------------------------------------------
; Failure Logging Helpers (append to fail_log_buf)
; -----------------------------------------------------------------------------
log_fault_failure:
    call log_str_si
    mov si, str_log_fault
    call log_str_si
    movzx eax, byte [fault_code]
    call log_hex8
    call log_crlf
    ret

; SI = name, EAX = exp_lo, EDX = exp_hi
log_qword_failure:
    push edx
    push eax
    call log_str_si
    mov si, str_log_got
    call log_str_si
    mov eax, [res_buf + 4]
    call log_hex32
    mov al, '_'
    call log_char
    mov eax, [res_buf + 0]
    call log_hex32
    mov si, str_log_exp
    call log_str_si
    pop eax                             ; exp_lo
    pop edx                             ; exp_hi
    push eax
    mov eax, edx
    call log_hex32
    mov al, '_'
    call log_char
    pop eax
    call log_hex32
    call log_crlf
    ret

log_char:
    push bx
    mov bx, [fail_log_pos]
    cmp bx, FAIL_LOG_MAX - 1
    jae .full
    mov [fail_log_buf + bx], al
    inc bx
    mov [fail_log_pos], bx
.full:
    pop bx
    ret

log_str_si:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    call log_char
    jmp .loop
.done:
    pop si
    pop ax
    ret

log_crlf:
    mov al, 13
    call log_char
    mov al, 10
    call log_char
    ret

log_hex8:
    push ax
    push cx
    mov cl, al
    shr al, 4
    call nibble_to_hex
    call log_char
    mov al, cl
    and al, 0x0F
    call nibble_to_hex
    call log_char
    pop cx
    pop ax
    ret

log_hex32:
    push eax
    push ecx
    mov ecx, 8
.loop:
    rol eax, 4
    push eax
    and al, 0x0F
    call nibble_to_hex
    call log_char
    pop eax
    loop .loop
    pop ecx
    pop eax
    ret

nibble_to_hex:
    cmp al, 10
    jb .digit
    add al, 'A' - 10
    ret
.digit:
    add al, '0'
    ret

; =============================================================================
; Summary & Failure Log Output
; =============================================================================
print_summary:
    mov bl, ATTR_CYAN
    mov si, str_sep
    call print_str_attr

    cmp word [groups_failed], 0
    jne .has_fail
    cmp word [groups_skipped], 0
    jne .has_skip
    mov bl, ATTR_GREEN
    mov si, str_res_pass
    jmp .pr_res
.has_skip:
    mov bl, ATTR_YELLOW
    mov si, str_res_part
    jmp .pr_res
.has_fail:
    mov bl, ATTR_RED
    mov si, str_res_fail
.pr_res:
    call print_str_attr

    mov bl, ATTR_BRIGHT
    mov ax, [groups_passed]
    call print_dec16
    mov bl, ATTR_NORMAL
    mov al, '/'
    call putchar_attr
    mov ax, [groups_total]
    call print_dec16
    mov si, str_sum_groups
    call print_str_attr

    mov ax, [sub_passed]
    call print_dec16
    mov al, '/'
    call putchar_attr
    mov ax, [sub_total]
    call print_dec16
    mov si, str_sum_sub
    call print_str_attr

    mov ax, [groups_failed]
    call print_dec16
    mov si, str_sum_fail
    call print_str_attr

    mov ax, [groups_skipped]
    call print_dec16
    mov si, str_sum_skip
    call print_str_attr
    call print_crlf
    ret

print_fail_log:
    mov cx, [fail_log_pos]
    test cx, cx
    jz .done
    mov bl, ATTR_RED
    mov si, str_fail_hdr
    call print_str_attr

    mov si, fail_log_buf
    mov bl, ATTR_YELLOW
.loop:
    lodsb
    call putchar_attr
    loop .loop
.done:
    ret

; =============================================================================
; =============================================================================
;                        BASE 3DNOW! INSTRUCTION TESTS
; =============================================================================
; =============================================================================

; -----------------------------------------------------------------------------
; 1. FEMMS - Fast Entry/Exit Multimedia State
; -----------------------------------------------------------------------------
test_femms:
    GROUP_START gn_femms

    ; Enter MMX/3DNow! state, then exit with FEMMS and verify:
    ;   - While in 3DNow!: no x87 tag is Empty (11b), i.e. (FTW & (FTW>>1) & 0x5555) == 0
    ;   - After FEMMS:     all x87 tags are Empty (FTW == 0xFFFF)
    GUARD_BEGIN .after
    fninit
    movq mm0, [vec_f_1_2]
    pfadd mm0, mm0
    fnstenv [x87_env]
    mov ax, [x87_env + 4]               ; FTW while in 3DNow!
    mov bx, ax
    shr bx, 1
    and ax, bx
    and ax, 0x5555                      ; Non-zero iff any x87 reg tag == 11 (Empty)
    movzx eax, ax
    mov [res_buf + 0], eax
    femms
    fnstenv [x87_env]
    mov ax, [x87_env + 4]               ; FTW must be 0xFFFF after FEMMS
    movzx eax, ax
    mov [res_buf + 4], eax
.after:
    GUARD_END
    CHECK_Q tn_femms_ftw, 0x00000000, 0x0000FFFF

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 2. PREFETCH / PREFETCHW (16-bit & 32-bit addressing)
; -----------------------------------------------------------------------------
test_prefetch:
    GROUP_START gn_prefetch

    mov bx, vec_f_1_2
    GUARD_BEGIN .a1
    prefetch [bx]
.a1:
    GUARD_END
    mov si, tn_prf_16
    call check_no_fault

    mov ebx, vec_f_1_2
    GUARD_BEGIN .a2
    prefetch [ebx]
.a2:
    GUARD_END
    mov si, tn_prf_32
    call check_no_fault

    mov bx, scratch_q
    GUARD_BEGIN .a3
    prefetchw [bx]
.a3:
    GUARD_END
    mov si, tn_prfw_16
    call check_no_fault

    mov ebx, scratch_q
    GUARD_BEGIN .a4
    prefetchw [ebx]
.a4:
    GUARD_END
    mov si, tn_prfw_32
    call check_no_fault

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 3. PAVGUSB - Packed Unsigned Byte Average: (a + b + 1) >> 1
; -----------------------------------------------------------------------------
test_pavgusb:
    GROUP_START gn_pavgusb

    ; reg-reg
    GUARD_BEGIN .a1
    movq mm0, [vec_pavg_a]
    movq mm1, [vec_pavg_b]
    pavgusb mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pavg_rr, 0x80020100, 0x23FFFF81

    ; reg-mem16
    mov bx, vec_pavg_b
    GUARD_BEGIN .a2
    movq mm0, [vec_pavg_a]
    pavgusb mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pavg_m16, 0x80020100, 0x23FFFF81

    ; reg-mem32
    mov ebx, vec_pavg_b
    GUARD_BEGIN .a3
    movq mm0, [vec_pavg_a]
    pavgusb mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pavg_m32, 0x80020100, 0x23FFFF81

    ; self-alias: avg(a, a) == a
    GUARD_BEGIN .a4
    movq mm0, [vec_pavg_a]
    pavgusb mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pavg_self, 0x7F010000, 0x12FFFE80

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 4. PMULHRW (NASM: pmulhrwa) - Packed Signed 16-bit Multiply High w/ Round
; -----------------------------------------------------------------------------
test_pmulhrw:
    GROUP_START gn_pmulhrw

    ; reg-reg: [0x4000, -0x4000, 0x7FFF, -0x8000] * [0x4000, 0x4000, 0x7FFF, -0x8000]
    GUARD_BEGIN .a1
    movq mm0, [vec_pmul_a]
    movq mm1, [vec_pmul_b]
    pmulhrwa mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pmul_rr, 0xF0001000, 0x40003FFF

    ; rounding boundary test (mem16)
    mov bx, vec_pmul2_b
    GUARD_BEGIN .a2
    movq mm0, [vec_pmul2_a]
    pmulhrwa mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pmul_m16, 0x00010000, 0x00000001

    ; mem32
    mov ebx, vec_pmul_b
    GUARD_BEGIN .a3
    movq mm0, [vec_pmul_a]
    pmulhrwa mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pmul_m32, 0xF0001000, 0x40003FFF

    ; self-alias: [0x4000, -0x4000, 0x7FFF, -0x8000]^2 -> [0x1000, 0x1000, 0x3FFF, 0x4000]
    GUARD_BEGIN .a4
    movq mm0, [vec_pmul_a]
    pmulhrwa mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pmul_self, 0x10001000, 0x40003FFF

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 5. PI2FD - Packed 32-bit Signed Integer to Float
; -----------------------------------------------------------------------------
test_pi2fd:
    GROUP_START gn_pi2fd

    ; reg-reg: (0, -1) -> (0.0, -1.0)
    GUARD_BEGIN .a1
    movq mm1, [vec_i_0_n1]
    pi2fd mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pi2fd_rr, F_PZERO, F_N1_0

    ; large values (mem16): (16777215, -2147483648) -> (16777215.0, -2147483648.0)
    mov bx, vec_i_big
    GUARD_BEGIN .a2
    pi2fd mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pi2fd_m16, F_16777215, F_N2G

    ; mem32
    mov ebx, vec_i_big
    GUARD_BEGIN .a3
    pi2fd mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pi2fd_m32, F_16777215, F_N2G

    ; self-alias
    GUARD_BEGIN .a4
    movq mm0, [vec_i_0_n1]
    pi2fd mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pi2fd_self, F_PZERO, F_N1_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 6. PF2ID - Packed Float to 32-bit Signed Integer (truncate toward zero)
; -----------------------------------------------------------------------------
test_pf2id:
    GROUP_START gn_pf2id

    ; reg-reg: (3.9, -3.9) -> (3, -3)
    GUARD_BEGIN .a1
    movq mm1, [vec_f_39_n39]
    pf2id mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pf2id_rr, 0x00000003, 0xFFFFFFFD

    ; zeros (mem16): (+0.0, -0.0) -> (0, 0)
    mov bx, vec_f_pz_nz
    GUARD_BEGIN .a2
    pf2id mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pf2id_m16, 0x00000000, 0x00000000

    ; exact large integers (mem32): (16777215.0, -2147483648.0)
    mov ebx, vec_f_big
    GUARD_BEGIN .a3
    pf2id mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pf2id_m32, 0x00FFFFFF, 0x80000000

    ; saturation: (3.0e9, -3.0e9) -> (0x7FFFFFFF, 0x80000000)
    GUARD_BEGIN .a4
    movq mm0, [vec_f_sat32]
    pf2id mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pf2id_sat, 0x7FFFFFFF, 0x80000000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 7. PFADD - Packed Floating-Point Addition
; -----------------------------------------------------------------------------
test_pfadd:
    GROUP_START gn_pfadd

    ; reg-reg: (1.5, -3.25) + (2.5, 0.25) = (4.0, -3.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_add_a]
    movq mm1, [vec_add_b]
    pfadd mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfadd_rr, F_4_0, F_N3_0

    ; mem16
    mov bx, vec_add_b
    GUARD_BEGIN .a2
    movq mm0, [vec_add_a]
    pfadd mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfadd_m16, F_4_0, F_N3_0

    ; mem32
    mov ebx, vec_add_b
    GUARD_BEGIN .a3
    movq mm0, [vec_add_a]
    pfadd mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfadd_m32, F_4_0, F_N3_0

    ; self-alias: (1.5, -2.5) + (1.5, -2.5) = (3.0, -5.0)
    GUARD_BEGIN .a4
    movq mm0, [vec_f_15_n25]
    pfadd mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfadd_self, F_3_0, F_N5_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 8. PFSUB - Packed Floating-Point Subtraction (dst - src)
; -----------------------------------------------------------------------------
test_pfsub:
    GROUP_START gn_pfsub

    ; reg-reg: (5.0, -2.0) - (1.5, 3.0) = (3.5, -5.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_sub_a]
    movq mm1, [vec_sub_b]
    pfsub mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfsub_rr, F_3_5, F_N5_0

    ; mem16
    mov bx, vec_sub_b
    GUARD_BEGIN .a2
    movq mm0, [vec_sub_a]
    pfsub mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfsub_m16, F_3_5, F_N5_0

    ; mem32
    mov ebx, vec_sub_b
    GUARD_BEGIN .a3
    movq mm0, [vec_sub_a]
    pfsub mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfsub_m32, F_3_5, F_N5_0

    ; self-alias: a - a = (0.0, 0.0)
    GUARD_BEGIN .a4
    movq mm0, [vec_sub_a]
    pfsub mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfsub_self, F_PZERO, F_PZERO

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 9. PFSUBR - Packed Floating-Point Reverse Subtraction (src - dst)
; -----------------------------------------------------------------------------
test_pfsubr:
    GROUP_START gn_pfsubr

    ; reg-reg: dst=(1.5, 3.0), src=(5.0, -2.0) -> src - dst = (3.5, -5.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_sub_b]
    movq mm1, [vec_sub_a]
    pfsubr mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfsubr_rr, F_3_5, F_N5_0

    ; mem16
    mov bx, vec_sub_a
    GUARD_BEGIN .a2
    movq mm0, [vec_sub_b]
    pfsubr mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfsubr_m16, F_3_5, F_N5_0

    ; mem32
    mov ebx, vec_sub_a
    GUARD_BEGIN .a3
    movq mm0, [vec_sub_b]
    pfsubr mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfsubr_m32, F_3_5, F_N5_0

    ; self-alias: a - a = (0.0, 0.0)
    GUARD_BEGIN .a4
    movq mm0, [vec_sub_a]
    pfsubr mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfsubr_self, F_PZERO, F_PZERO

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 10. PFMUL - Packed Floating-Point Multiplication
; -----------------------------------------------------------------------------
test_pfmul:
    GROUP_START gn_pfmul

    ; reg-reg: (1.5, -2.5) * (2.0, -4.0) = (3.0, 10.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_f_15_n25]
    movq mm1, [vec_mul_b]
    pfmul mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfmul_rr, F_3_0, F_10_0

    ; mem16
    mov bx, vec_mul_b
    GUARD_BEGIN .a2
    movq mm0, [vec_f_15_n25]
    pfmul mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfmul_m16, F_3_0, F_10_0

    ; mem32
    mov ebx, vec_mul_b
    GUARD_BEGIN .a3
    movq mm0, [vec_f_15_n25]
    pfmul mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfmul_m32, F_3_0, F_10_0

    ; self-alias: (2.0, -2.5)^2 = (4.0, 6.25)
    GUARD_BEGIN .a4
    movq mm0, [vec_f_2_n25]
    pfmul mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfmul_self, F_4_0, F_6_25

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 11. PFACC - Packed Floating-Point Accumulate
;     dst[0] = dst[0] + dst[1], dst[1] = src[0] + src[1]
; -----------------------------------------------------------------------------
test_pfacc:
    GROUP_START gn_pfacc

    ; reg-reg: dst=(1.0, 2.5), src=(3.0, -0.5) -> (3.5, 2.5)
    GUARD_BEGIN .a1
    movq mm0, [vec_acc_a]
    movq mm1, [vec_acc_b]
    pfacc mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfacc_rr, F_3_5, F_2_5

    ; mem16
    mov bx, vec_acc_b
    GUARD_BEGIN .a2
    movq mm0, [vec_acc_a]
    pfacc mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfacc_m16, F_3_5, F_2_5

    ; mem32
    mov ebx, vec_acc_b
    GUARD_BEGIN .a3
    movq mm0, [vec_acc_a]
    pfacc mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfacc_m32, F_3_5, F_2_5

    ; self-alias: mm0=(1.0, 2.5) -> (3.5, 3.5)
    GUARD_BEGIN .a4
    movq mm0, [vec_acc_a]
    pfacc mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfacc_self, F_3_5, F_3_5

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 12. PFCMPEQ - Packed Floating-Point Compare Equal
; -----------------------------------------------------------------------------
test_pfcmpeq:
    GROUP_START gn_pfcmpeq

    ; reg-reg: (2.0, -1.5) == (2.0, 1.5) -> (0xFFFFFFFF, 0)
    GUARD_BEGIN .a1
    movq mm0, [vec_cmp_a]
    movq mm1, [vec_cmp_b]
    pfcmpeq mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_cmpeq_rr, 0xFFFFFFFF, 0x00000000

    ; +0.0 == -0.0 and -0.0 == +0.0 -> (0xFFFFFFFF, 0xFFFFFFFF)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_pz_nz]
    movq mm1, [vec_f_nz_pz]
    pfcmpeq mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_cmpeq_z, 0xFFFFFFFF, 0xFFFFFFFF

    ; mem16
    mov bx, vec_cmp_b
    GUARD_BEGIN .a3
    movq mm0, [vec_cmp_a]
    pfcmpeq mm0, [bx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_cmpeq_m16, 0xFFFFFFFF, 0x00000000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 13. PFCMPGE - Packed Floating-Point Compare Greater Than or Equal
; -----------------------------------------------------------------------------
test_pfcmpge:
    GROUP_START gn_pfcmpge

    ; (-2.0, 2.0) >= (-1.0, 2.0) -> (0, 0xFFFFFFFF)
    GUARD_BEGIN .a1
    movq mm0, [vec_cmp2_a]
    movq mm1, [vec_cmp2_b]
    pfcmpge mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_cmpge_rr, 0x00000000, 0xFFFFFFFF

    ; (+0.0, -0.0) >= (-0.0, +0.0) -> (0xFFFFFFFF, 0xFFFFFFFF)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_pz_nz]
    movq mm1, [vec_f_nz_pz]
    pfcmpge mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_cmpge_z, 0xFFFFFFFF, 0xFFFFFFFF

    ; mem16: (3.0, -3.0) >= (1.5, -1.5) -> (0xFFFFFFFF, 0)
    mov bx, vec_f_15_n15
    GUARD_BEGIN .a3
    movq mm0, [vec_f_3_n3]
    pfcmpge mm0, [bx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_cmpge_m16, 0xFFFFFFFF, 0x00000000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 14. PFCMPGT - Packed Floating-Point Compare Greater Than
; -----------------------------------------------------------------------------
test_pfcmpgt:
    GROUP_START gn_pfcmpgt

    ; (-1.0, 2.0) > (-2.0, 2.0) -> (0xFFFFFFFF, 0)
    GUARD_BEGIN .a1
    movq mm0, [vec_cmp2_b]
    movq mm1, [vec_cmp2_a]
    pfcmpgt mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_cmpgt_rr, 0xFFFFFFFF, 0x00000000

    ; (+0.0, -0.0) > (-0.0, +0.0) -> (0, 0)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_pz_nz]
    movq mm1, [vec_f_nz_pz]
    pfcmpgt mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_cmpgt_z, 0x00000000, 0x00000000

    ; mem16: (3.0, -3.0) > (1.5, -1.5) -> (0xFFFFFFFF, 0)
    mov bx, vec_f_15_n15
    GUARD_BEGIN .a3
    movq mm0, [vec_f_3_n3]
    pfcmpgt mm0, [bx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_cmpgt_m16, 0xFFFFFFFF, 0x00000000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 15. PFMIN - Packed Floating-Point Minimum
; -----------------------------------------------------------------------------
test_pfmin:
    GROUP_START gn_pfmin

    ; reg-reg: min((3.0, -3.0), (1.5, -1.5)) = (1.5, -3.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_f_3_n3]
    movq mm1, [vec_f_15_n15]
    pfmin mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfmin_rr, F_1_5, F_N3_0

    ; zero rule (AMD 21928 Table 11): min(-0.0, 1.0) = +0.0; min(-0.0, -0.0) = +0.0
    GUARD_BEGIN .a2
    movq mm0, [vec_f_nz_nz]
    movq mm1, [vec_f_1_nz]
    pfmin mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfmin_z, F_PZERO, F_PZERO

    ; mem16: min((+0.0, 2.0), (-1.0, 5.0)) = (-1.0, 2.0)
    mov bx, vec_f_n1_5
    GUARD_BEGIN .a3
    movq mm0, [vec_f_pz_2]
    pfmin mm0, [bx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfmin_m16, F_N1_0, F_2_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 16. PFMAX - Packed Floating-Point Maximum
; -----------------------------------------------------------------------------
test_pfmax:
    GROUP_START gn_pfmax

    ; reg-reg: max((3.0, -3.0), (1.5, -1.5)) = (3.0, -1.5)
    GUARD_BEGIN .a1
    movq mm0, [vec_f_3_n3]
    movq mm1, [vec_f_15_n15]
    pfmax mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfmax_rr, F_3_0, F_N1_5

    ; zero rule (AMD 21928 Table 12): max(-0.0, -1.0) = +0.0; max(-0.0, -0.0) = +0.0
    GUARD_BEGIN .a2
    movq mm0, [vec_f_nz_nz]
    movq mm1, [vec_f_n1_nz]
    pfmax mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfmax_z, F_PZERO, F_PZERO

    ; mem16: max((+0.0, 2.0), (-1.0, 5.0)) = (+0.0, 5.0)
    mov bx, vec_f_n1_5
    GUARD_BEGIN .a3
    movq mm0, [vec_f_pz_2]
    pfmax mm0, [bx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfmax_m16, F_PZERO, F_5_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 17. PFRCP - Packed Floating-Point Reciprocal Approximation
;     Computes ~1/src[0] (14-bit) and broadcasts to BOTH lanes.
; -----------------------------------------------------------------------------
test_pfrcp:
    GROUP_START gn_pfrcp

    ; 1/2.0 ~= 0.5 (high lane is 9.0, must be ignored; both dst lanes equal)
    GUARD_BEGIN .a1
    movq mm1, [vec_rcp_2_9]
    pfrcp mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_BCAST_APPROX tn_pfrcp_2, F_0_5, 1024

    ; 1/3.0 ~= 0.333333 (mem16)
    mov bx, vec_rcp_3_7
    GUARD_BEGIN .a2
    pfrcp mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_BCAST_APPROX tn_pfrcp_3, F_RCP_3, 1024

    ; 1/-4.0 ~= -0.25 (negative sign preserved, mem32)
    mov ebx, vec_rcp_n4_1
    GUARD_BEGIN .a3
    pfrcp mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_BCAST_APPROX tn_pfrcp_n4, F_N0_25, 1024

    ; self-alias: pfrcp mm0, mm0 on (2.0, 9.0)
    GUARD_BEGIN .a4
    movq mm0, [vec_rcp_2_9]
    pfrcp mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_BCAST_APPROX tn_pfrcp_self, F_0_5, 1024

    ; +0.0 -> +max normal (0x7F7FFFFF) in both lanes (AMD 21928 Table 14)
    GUARD_BEGIN .a5
    movq mm1, [vec_f_pz_2]
    pfrcp mm0, mm1
    movq [res_buf], mm0
.a5:
    GUARD_END
    CHECK_Q tn_pfrcp_pz, F_PMAXNORM, F_PMAXNORM

    ; -0.0 -> -max normal (0xFF7FFFFF) in both lanes (AMD 21928 Table 14)
    GUARD_BEGIN .a6
    movq mm1, [vec_f_nz_pz]
    pfrcp mm0, mm1
    movq [res_buf], mm0
.a6:
    GUARD_END
    CHECK_Q tn_pfrcp_nz, F_NMAXNORM, F_NMAXNORM

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 18. PFRCPIT1 / PFRCPIT2 - Full 24-bit Reciprocal Newton-Raphson Sequence
; -----------------------------------------------------------------------------
test_pfrcpit:
    GROUP_START gn_pfrcpit

    ; Standard AMD 21928 sequence for 1/3.0 (reg-reg)
    ;   movq mm0, x (both lanes = 3.0)
    ;   pfrcp mm1, mm0
    ;   pfrcpit1 mm0, mm1
    ;   pfrcpit2 mm0, mm1
    GUARD_BEGIN .a1
    movq mm0, [vec_f_3_3]
    pfrcp mm1, mm0
    pfrcpit1 mm0, mm1
    pfrcpit2 mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_BCAST_APPROX tn_rcpit_3, F_RCP_3, 4

    ; 1/7.0 (reg-reg)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_7_7]
    pfrcp mm1, mm0
    pfrcpit1 mm0, mm1
    pfrcpit2 mm0, mm1
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_BCAST_APPROX tn_rcpit_7, F_RCP_7, 4

    ; 1/-3.0 (negative value)
    GUARD_BEGIN .a3
    movq mm0, [vec_f_n3_n3]
    pfrcp mm1, mm0
    pfrcpit1 mm0, mm1
    pfrcpit2 mm0, mm1
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_BCAST_APPROX tn_rcpit_n3, F_NRCP_3, 4

    ; Memory operand form of pfrcpit1 and pfrcpit2
    mov bx, scratch_q
    GUARD_BEGIN .a4
    movq mm0, [vec_f_7_7]
    pfrcp mm1, mm0
    movq [bx], mm1
    pfrcpit1 mm0, [bx]
    pfrcpit2 mm0, [bx]
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_BCAST_APPROX tn_rcpit_mem, F_RCP_7, 4

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 19. PFRSQRT - Packed Floating-Point Reciprocal Square Root Approximation
;     Computes ~1/sqrt(|src[0]|) with src[0]'s sign, broadcast to BOTH lanes.
; -----------------------------------------------------------------------------
test_pfrsqrt:
    GROUP_START gn_pfrsqrt

    ; 1/sqrt(4.0) ~= 0.5 (high lane ignored)
    GUARD_BEGIN .a1
    movq mm1, [vec_rsq_4_9]
    pfrsqrt mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqrt_4, F_0_5, 512

    ; 1/sqrt(2.0) ~= 0.707107 (mem16)
    mov bx, vec_f_2_2
    GUARD_BEGIN .a2
    pfrsqrt mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqrt_2, F_RSQ_2, 512

    ; 1/sqrt(-4.0) ~= -0.5 (AMD 21928: magnitude sqrt, source sign retained!)
    mov ebx, vec_rcp_n4_1
    GUARD_BEGIN .a3
    pfrsqrt mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqrt_n4, F_N0_5, 512

    ; self-alias
    GUARD_BEGIN .a4
    movq mm0, [vec_rsq_4_9]
    pfrsqrt mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqrt_self, F_0_5, 512

    ; +0.0 -> +max normal (0x7F7FFFFF) in both lanes
    GUARD_BEGIN .a5
    movq mm1, [vec_f_pz_2]
    pfrsqrt mm0, mm1
    movq [res_buf], mm0
.a5:
    GUARD_END
    CHECK_Q tn_rsqrt_pz, F_PMAXNORM, F_PMAXNORM

    ; -0.0 -> -max normal (0xFF7FFFFF) in both lanes
    GUARD_BEGIN .a6
    movq mm1, [vec_f_nz_pz]
    pfrsqrt mm0, mm1
    movq [res_buf], mm0
.a6:
    GUARD_END
    CHECK_Q tn_rsqrt_nz, F_NMAXNORM, F_NMAXNORM

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 20. PFRSQIT1 + PFRCPIT2 - Full 24-bit Reciprocal Sqrt Newton-Raphson Sequence
; -----------------------------------------------------------------------------
test_pfrsqit:
    GROUP_START gn_pfrsqit

    ; Standard AMD 21928 sequence for 1/sqrt(2.0):
    ;   movq mm0, x (both lanes = 2.0)
    ;   pfrsqrt mm1, mm0
    ;   movq mm2, mm1
    ;   pfmul mm1, mm1
    ;   pfrsqit1 mm1, mm0
    ;   pfrcpit2 mm1, mm2
    GUARD_BEGIN .a1
    movq mm0, [vec_f_2_2]
    pfrsqrt mm1, mm0
    movq mm2, mm1
    pfmul mm1, mm1
    pfrsqit1 mm1, mm0
    pfrcpit2 mm1, mm2
    movq [res_buf], mm1
.a1:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqit_2, F_RSQ_2, 4

    ; 1/sqrt(3.0)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_3_3]
    pfrsqrt mm1, mm0
    movq mm2, mm1
    pfmul mm1, mm1
    pfrsqit1 mm1, mm0
    pfrcpit2 mm1, mm2
    movq [res_buf], mm1
.a2:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqit_3, F_RSQ_3, 4

    ; 1/sqrt(5.0) with memory operand on pfrsqit1
    mov bx, vec_f_5_5
    GUARD_BEGIN .a3
    pfrsqrt mm1, [bx]
    movq mm2, mm1
    pfmul mm1, mm1
    pfrsqit1 mm1, [bx]
    pfrcpit2 mm1, mm2
    movq [res_buf], mm1
.a3:
    GUARD_END
    CHECK_BCAST_APPROX tn_rsqit_5m, F_RSQ_5, 4

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 21. ALLREGS - Exercise all 8 MMX registers (mm0..mm7)
; -----------------------------------------------------------------------------
test_allregs:
    GROUP_START gn_allregs

    ; Load (1.0, 2.0) into mm0, propagate through mm1..mm7 via pfadd:
    ;   mm1 = mm0 + mm0 = (2, 4)
    ;   mm2 = mm1 + mm0 = (3, 6)
    ;   mm3 = mm2 + mm0 = (4, 8)
    ;   mm4 = mm3 - mm1 = (2, 4)
    ;   mm5 = mm4 * mm1 = (4, 16) -> wait let's keep exact small ints:
    ;   mm5 = mm4 + mm2 = (5, 10)
    ;   mm6 = mm5 - mm3 = (1, 2)
    ;   mm7 = mm6 + mm5 = (6, 12)
    ;   mm0 = mm7 - mm0 = (5, 10)
    GUARD_BEGIN .a1
    movq mm0, [vec_f_1_2]               ; (1, 2)
    movq mm1, mm0
    pfadd mm1, mm0                      ; (2, 4)
    movq mm2, mm1
    pfadd mm2, mm0                      ; (3, 6)
    movq mm3, mm2
    pfadd mm3, mm0                      ; (4, 8)
    movq mm4, mm3
    pfsub mm4, mm1                      ; (2, 4)
    movq mm5, mm4
    pfadd mm5, mm2                      ; (5, 10)
    movq mm6, mm5
    pfsub mm6, mm3                      ; (1, 2)
    movq mm7, mm6
    pfadd mm7, mm5                      ; (6, 12)
    pfsubr mm0, mm7                     ; mm7 - mm0 = (5, 10)
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_allregs, F_5_0, F_10_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 22. ADDRMODE - 16-bit/32-bit EA, SIB, disp8/disp16, ES override, unaligned
; -----------------------------------------------------------------------------
test_addrmode:
    GROUP_START gn_addrmode

    ; 16-bit [si + 8]
    mov si, addr_table
    GUARD_BEGIN .a1
    movq mm0, [vec_f_1_2]
    pfadd mm0, [si + 8]                 ; addr_table+8 = (2.0, 3.0) -> (3.0, 5.0)
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_ea_disp8, F_3_0, F_5_0

    ; 16-bit [bp + di + disp16]
    push bp
    mov bp, addr_table - 0x100
    mov di, 0x0110                      ; bp + di = addr_table + 16 = (4.0, 5.0)
    GUARD_BEGIN .a2
    movq mm0, [vec_f_1_2]
    pfadd mm0, [bp + di]                ; -> (5.0, 7.0)
    movq [res_buf], mm0
.a2:
    GUARD_END
    pop bp
    CHECK_Q tn_ea_bpdi, F_5_0, F_7_0

    ; 32-bit SIB [esi + edi*4 + 8]
    mov esi, addr_table
    mov edi, 2                          ; 2*4 + 8 = 16 -> addr_table+16 = (4.0, 5.0)
    GUARD_BEGIN .a3
    movq mm0, [vec_f_1_2]
    pfadd mm0, [esi + edi*4 + 8]        ; -> (5.0, 7.0)
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_ea_sib32, F_5_0, F_7_0

    ; Segment override es:[bx] with ES = 0x0010 (base 0x100)
    push es
    mov ax, 0x0010
    mov es, ax
    mov bx, addr_table + 8 - 0x0100
    GUARD_BEGIN .a4
    movq mm0, [vec_f_1_2]
    pfadd mm0, [es:bx]                  ; -> (3.0, 5.0)
    movq [res_buf], mm0
.a4:
    GUARD_END
    pop es
    CHECK_Q tn_ea_es, F_3_0, F_5_0

    ; Unaligned memory operand (offset +1)
    mov bx, unaligned_pad + 1
    GUARD_BEGIN .a5
    movq mm0, [vec_f_1_2]
    pfadd mm0, [bx]                     ; unaligned (2.0, 3.0) -> (3.0, 5.0)
    movq [res_buf], mm0
.a5:
    GUARD_END
    CHECK_Q tn_ea_unalign, F_3_0, F_5_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 23. X87STATE - Verify TOP=0 & FTW=0 on 3DNow! entry, FTW=0xFFFF on FEMMS
; -----------------------------------------------------------------------------
test_x87state:
    GROUP_START gn_x87state

    ; Push 2 values onto x87 stack so TOP != 0 (TOP becomes 6) and 6 regs Empty.
    ; Then execute a 3DNow! instruction and verify TOP==0 and no tag is Empty (11b).
    GUARD_BEGIN .a1
    fninit
    fld1
    fld1
    movq mm0, [vec_f_1_2]
    pfmul mm0, mm0
    fnstenv [x87_env]
    mov ax, [x87_env + 2]               ; FSW: bits 13:11 = TOP
    and ax, 0x3800
    movzx eax, ax
    mov [res_buf + 0], eax
    mov ax, [x87_env + 4]               ; FTW: check no 2-bit tag == 11 (Empty)
    mov bx, ax
    shr bx, 1
    and ax, bx
    and ax, 0x5555
    movzx eax, ax
    mov [res_buf + 4], eax
    femms
.a1:
    GUARD_END
    CHECK_Q tn_x87_enter, 0x00000000, 0x00000000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 24. CR0_TS - Verify CR0.TS=1 causes #NM (INT 7) on PFADD and FEMMS
; -----------------------------------------------------------------------------
test_cr0_ts:
    GROUP_START gn_cr0_ts

    ; Ensure clean exit first
    GUARD_BEGIN .prep
    femms
.prep:
    GUARD_END

    ; Set CR0.TS=1, run PFADD -> must trap with INT 7 (#NM)
    mov eax, cr0
    or eax, 0x00000008
    mov cr0, eax

    GUARD_BEGIN .after_pfadd
    pfadd mm0, mm0
.after_pfadd:
    GUARD_END
    clts                                ; Safety clear if no trap occurred
    mov si, tn_ts_pfadd
    mov al, 7
    call check_fault_eq

    ; Set CR0.TS=1, run FEMMS -> must trap with INT 7 (#NM)
    mov eax, cr0
    or eax, 0x00000008
    mov cr0, eax

    GUARD_BEGIN .after_femms
    femms
.after_femms:
    GUARD_END
    clts
    mov si, tn_ts_femms
    mov al, 7
    call check_fault_eq

    ; With CR0.TS=0, PFADD + FEMMS must succeed without fault
    GUARD_BEGIN .after_ok
    pfadd mm0, mm0
    femms
.after_ok:
    GUARD_END
    mov si, tn_ts_clear
    call check_no_fault

    GROUP_DONE
    ret

; =============================================================================
; =============================================================================
;                   ENHANCED 3DNOW! (3DNOW!+) INSTRUCTION TESTS
; =============================================================================
; =============================================================================

; -----------------------------------------------------------------------------
; 25. PI2FW - Packed 16-bit Signed Int (low word of each dword) to Float
; -----------------------------------------------------------------------------
test_pi2fw:
    GROUP_START gn_pi2fw

    ; reg-reg: [0xDEAD_FFF6 (-10), 0xBEEF_002A (+42)] -> (-10.0, 42.0)
    ; Upper 16 bits of each 32-bit lane (0xDEAD, 0xBEEF) MUST be ignored!
    GUARD_BEGIN .a1
    movq mm1, [vec_pi2fw_a]
    pi2fw mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pi2fw_rr, F_N10_0, F_42_0

    ; extremes (mem16): [0x1234_8000 (-32768), 0x5678_7FFF (+32767)]
    mov bx, vec_pi2fw_b
    GUARD_BEGIN .a2
    pi2fw mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pi2fw_m16, F_N32768, F_32767

    ; mem32
    mov ebx, vec_pi2fw_a
    GUARD_BEGIN .a3
    pi2fw mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pi2fw_m32, F_N10_0, F_42_0

    ; self-alias
    GUARD_BEGIN .a4
    movq mm0, [vec_pi2fw_a]
    pi2fw mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pi2fw_self, F_N10_0, F_42_0

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 26. PF2IW - Packed Float to Saturated 16-bit Signed Int, Sign-Extended to 32b
; -----------------------------------------------------------------------------
test_pf2iw:
    GROUP_START gn_pf2iw

    ; reg-reg: (3.9, -3.9) -> (0x00000003, 0xFFFFFFFD)
    GUARD_BEGIN .a1
    movq mm1, [vec_f_39_n39]
    pf2iw mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pf2iw_rr, 0x00000003, 0xFFFFFFFD

    ; saturation (mem16): (100000.0, -100000.0) -> (0x00007FFF, 0xFFFF8000)
    mov bx, vec_f_sat16
    GUARD_BEGIN .a2
    pf2iw mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pf2iw_sat, 0x00007FFF, 0xFFFF8000

    ; mem32
    mov ebx, vec_f_39_n39
    GUARD_BEGIN .a3
    pf2iw mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pf2iw_m32, 0x00000003, 0xFFFFFFFD

    ; self-alias
    GUARD_BEGIN .a4
    movq mm0, [vec_f_sat16]
    pf2iw mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pf2iw_self, 0x00007FFF, 0xFFFF8000

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 27. PFNACC - Packed Floating-Point Negative Accumulate
;     dst[0] = dst[0] - dst[1], dst[1] = src[0] - src[1]
; -----------------------------------------------------------------------------
test_pfnacc:
    GROUP_START gn_pfnacc

    ; reg-reg: dst=(5.0, 1.5), src=(2.0, 6.0) -> (3.5, -4.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_nacc_a]
    movq mm1, [vec_nacc_b]
    pfnacc mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfnacc_rr, F_3_5, F_N4_0

    ; mem16
    mov bx, vec_nacc_b
    GUARD_BEGIN .a2
    movq mm0, [vec_nacc_a]
    pfnacc mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfnacc_m16, F_3_5, F_N4_0

    ; mem32
    mov ebx, vec_nacc_b
    GUARD_BEGIN .a3
    movq mm0, [vec_nacc_a]
    pfnacc mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfnacc_m32, F_3_5, F_N4_0

    ; self-alias: (5.0, 1.5) -> (3.5, 3.5)
    GUARD_BEGIN .a4
    movq mm0, [vec_nacc_a]
    pfnacc mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfnacc_self, F_3_5, F_3_5

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 28. PFPNACC - Packed Floating-Point Mixed Positive-Negative Accumulate
;     dst[0] = dst[0] - dst[1], dst[1] = src[0] + src[1]
; -----------------------------------------------------------------------------
test_pfpnacc:
    GROUP_START gn_pfpnacc

    ; reg-reg: dst=(5.0, 1.5), src=(2.0, 6.0) -> (3.5, 8.0)
    GUARD_BEGIN .a1
    movq mm0, [vec_nacc_a]
    movq mm1, [vec_nacc_b]
    pfpnacc mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pfpnacc_rr, F_3_5, F_8_0

    ; mem16
    mov bx, vec_nacc_b
    GUARD_BEGIN .a2
    movq mm0, [vec_nacc_a]
    pfpnacc mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pfpnacc_m16, F_3_5, F_8_0

    ; mem32
    mov ebx, vec_nacc_b
    GUARD_BEGIN .a3
    movq mm0, [vec_nacc_a]
    pfpnacc mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pfpnacc_m32, F_3_5, F_8_0

    ; self-alias: (5.0, 1.5) -> (5.0-1.5, 5.0+1.5) = (3.5, 6.5)
    GUARD_BEGIN .a4
    movq mm0, [vec_nacc_a]
    pfpnacc mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pfpnacc_self, F_3_5, F_6_5

    GROUP_DONE
    ret

; -----------------------------------------------------------------------------
; 29. PSWAPD - Packed Swap Doubleword
; -----------------------------------------------------------------------------
test_pswapd:
    GROUP_START gn_pswapd

    ; reg-reg
    GUARD_BEGIN .a1
    movq mm1, [vec_swap]
    pswapd mm0, mm1
    movq [res_buf], mm0
.a1:
    GUARD_END
    CHECK_Q tn_pswapd_rr, 0xAABBCCDD, 0x11223344

    ; mem16
    mov bx, vec_swap
    GUARD_BEGIN .a2
    pswapd mm0, [bx]
    movq [res_buf], mm0
.a2:
    GUARD_END
    CHECK_Q tn_pswapd_m16, 0xAABBCCDD, 0x11223344

    ; mem32
    mov ebx, vec_swap
    GUARD_BEGIN .a3
    pswapd mm0, [ebx]
    movq [res_buf], mm0
.a3:
    GUARD_END
    CHECK_Q tn_pswapd_m32, 0xAABBCCDD, 0x11223344

    ; self-alias: swap mm0 in place!
    GUARD_BEGIN .a4
    movq mm0, [vec_swap]
    pswapd mm0, mm0
    movq [res_buf], mm0
.a4:
    GUARD_END
    CHECK_Q tn_pswapd_self, 0xAABBCCDD, 0x11223344

    GROUP_DONE
    ret

; =============================================================================
; Console (VGA INT 10h Color) & COM1 Serial (0x3F8) Output Routines
; =============================================================================
serial_init:
    mov byte [serial_ok], 0
    mov dx, 0x3FD                       ; LSR
    in al, dx
    cmp al, 0xFF                        ; No UART present?
    je .done

    mov dx, 0x3F9                       ; IER: disable interrupts
    xor al, al
    out dx, al
    mov dx, 0x3FB                       ; LCR: enable DLAB
    mov al, 0x80
    out dx, al
    mov dx, 0x3F8                       ; DLL: 115200 baud (divisor 1)
    mov al, 0x01
    out dx, al
    mov dx, 0x3F9                       ; DLH: 0
    xor al, al
    out dx, al
    mov dx, 0x3FB                       ; LCR: 8N1
    mov al, 0x03
    out dx, al
    mov dx, 0x3FA                       ; FCR: enable & clear FIFOs
    mov al, 0xC7
    out dx, al
    mov dx, 0x3FC                       ; MCR: DTR + RTS
    mov al, 0x03
    out dx, al
    mov byte [serial_ok], 1
.done:
    ret

serial_putc:
    cmp byte [serial_ok], 0
    je .done
    push ax
    push cx
    push dx
    mov ah, al
    mov cx, 4000
    mov dx, 0x3FD
.wait:
    in al, dx
    test al, 0x20                       ; THRE
    jnz .send
    loop .wait
    jmp .ret
.send:
    mov dx, 0x3F8
    mov al, ah
    out dx, al
.ret:
    pop dx
    pop cx
    pop ax
.done:
    ret

; putchar_attr: AL = char, BL = VGA color attribute
putchar_attr:
    push ax
    push bx
    push cx
    call serial_putc

    cmp al, 13
    je .teletype
    cmp al, 10
    je .teletype

    ; Write character + color attribute at cursor without advancing
    push ax
    mov ah, 0x09
    xor bh, bh
    mov cx, 1
    int 0x10
    pop ax

.teletype:
    ; Advance cursor & handle scrolling via BIOS teletype
    mov ah, 0x0E
    xor bh, bh
    int 0x10
    pop cx
    pop bx
    pop ax
    ret

; print_str_attr: SI = NUL-terminated string, BL = VGA color attribute
print_str_attr:
    push ax
    push si
.loop:
    lodsb
    test al, al
    jz .done
    call putchar_attr
    jmp .loop
.done:
    pop si
    pop ax
    ret

print_crlf:
    push ax
    mov al, 13
    call putchar_attr
    mov al, 10
    call putchar_attr
    pop ax
    ret

; print_dec16: AX = unsigned 16-bit integer, BL = VGA color attribute
print_dec16:
    push ax
    push cx
    push dx
    push si
    xor cx, cx
    mov si, 10
.div_loop:
    xor dx, dx
    div si
    push dx
    inc cx
    test ax, ax
    jnz .div_loop
.pr_loop:
    pop ax
    add al, '0'
    call putchar_attr
    loop .pr_loop
    pop si
    pop dx
    pop cx
    pop ax
    ret

; =============================================================================
; Test Vectors (8-byte aligned)
; =============================================================================
align 8
vec_f_1_2:      dd F_1_0,     F_2_0
vec_f_2_2:      dd F_2_0,     F_2_0
vec_f_3_3:      dd F_3_0,     F_3_0
vec_f_n3_n3:    dd F_N3_0,    F_N3_0
vec_f_5_5:      dd F_5_0,     F_5_0
vec_f_7_7:      dd F_7_0,     F_7_0
vec_f_15_n25:   dd F_1_5,     F_N2_5
vec_f_2_n25:    dd F_2_0,     F_N2_5
vec_f_3_n3:     dd F_3_0,     F_N3_0
vec_f_15_n15:   dd F_1_5,     F_N1_5
vec_f_39_n39:   dd F_3_9,     F_N3_9
vec_f_pz_nz:    dd F_PZERO,   F_NZERO
vec_f_nz_pz:    dd F_NZERO,   F_PZERO
vec_f_nz_nz:    dd F_NZERO,   F_NZERO
vec_f_1_nz:     dd F_1_0,     F_NZERO
vec_f_n1_nz:    dd F_N1_0,    F_NZERO
vec_f_pz_2:     dd F_PZERO,   F_2_0
vec_f_n1_5:     dd F_N1_0,    F_5_0
vec_f_big:      dd F_16777215, F_N2G
vec_f_sat32:    dd F_3E9,     F_N3E9
vec_f_sat16:    dd F_100000,  F_N100000

vec_pavg_a:     dd 0x7F010000, 0x12FFFE80
vec_pavg_b:     dd 0x80020100, 0x34FFFF81
vec_pmul_a:     dd 0xC0004000, 0x80007FFF
vec_pmul_b:     dd 0x40004000, 0x80007FFF
vec_pmul2_a:    dd 0x00020001, 0x8000FFFF
vec_pmul2_b:    dd 0x40007FFF, 0x00018000
vec_i_0_n1:     dd 0x00000000, 0xFFFFFFFF
vec_i_big:      dd 0x00FFFFFF, 0x80000000
vec_add_a:      dd F_1_5,     F_N3_25
vec_add_b:      dd F_2_5,     F_0_25
vec_sub_a:      dd F_5_0,     F_N2_0
vec_sub_b:      dd F_1_5,     F_3_0
vec_mul_b:      dd F_2_0,     F_N4_0
vec_acc_a:      dd F_1_0,     F_2_5
vec_acc_b:      dd F_3_0,     F_N0_5
vec_cmp_a:      dd F_2_0,     F_N1_5
vec_cmp_b:      dd F_2_0,     F_1_5
vec_cmp2_a:     dd F_N2_0,    F_2_0
vec_cmp2_b:     dd F_N1_0,    F_2_0
vec_rcp_2_9:    dd F_2_0,     F_9_0
vec_rcp_3_7:    dd F_3_0,     F_7_0
vec_rcp_n4_1:   dd F_N4_0,    F_1_0
vec_rsq_4_9:    dd F_4_0,     F_9_0

vec_pi2fw_a:    dd 0xDEADFFF6, 0xBEEF002A
vec_pi2fw_b:    dd 0x12348000, 0x56787FFF
vec_nacc_a:     dd F_5_0,     F_1_5
vec_nacc_b:     dd F_2_0,     F_6_0
vec_swap:       dd 0x11223344, 0xAABBCCDD

addr_table:
    dd F_0_5, F_0_5                     ; +0
    dd F_2_0, F_3_0                     ; +8
    dd F_4_0, F_5_0                     ; +16

unaligned_pad:
    db 0xCC
    dd F_2_0, F_3_0                     ; intentionally unaligned (+1)

align 8
res_buf:        dq 0
scratch_q:      dq 0
x87_env:        times 28 db 0

; =============================================================================
; Strings & Tables
; =============================================================================
str_banner:     db '=== 3DNow! & Enhanced 3DNow! Instruction Test Suite ===', 13, 10, 0
str_no_cpuid:   db 'ERROR: CPUID instruction not supported on this CPU.', 13, 10, 0
str_cpu_pfx:    db 'CPU: ', 0
str_brand_pfx:  db 'Brand: ', 0
str_feat_mmx:   db ' | MMX:', 0
str_feat_3dn:   db ' 3DNow:', 0
str_feat_3dne:  db ' 3DNow+:', 0
str_feat_mmxe:  db ' MMXExt:', 0
str_feat_prf:   db ' Prf:', 0

str_sec_base:   db 13, 10, 'Base 3DNow! (24 groups):', 13, 10, 0
str_sec_ext:    db 13, 10, 'Enhanced 3DNow!+ (5 groups):', 13, 10, 0
str_sep:        db '------------------------------------------------------------------------', 13, 10, 0
str_res_pass:   db 'PASS: ', 0
str_res_part:   db 'PARTIAL (some skipped): ', 0
str_res_fail:   db 'FAIL: ', 0
str_sum_groups: db ' groups (', 0
str_sum_sub:    db ' subtests), ', 0
str_sum_fail:   db ' failed, ', 0
str_sum_skip:   db ' skipped', 0
str_fail_hdr:   db 'Failure details:', 13, 10, 0
str_done_prompt: db 13, 10, '=== DONE === Press [R] to rerun, [F] to force all tests.', 13, 10, 0

str_tag_ok:     db '[OK]', 0
str_tag_fail:   db '[FAIL]', 0
str_tag_skip:   db '[SKIP]', 0

str_log_fault:  db ': FAULT INT 0x', 0
str_log_got:    db ': got=', 0
str_log_exp:    db ' exp=', 0
str_log_exp_flt: db ': exp INT 0x', 0
str_log_got_flt: db ' got INT 0x', 0

; Group Names
gn_femms:       db 'FEMMS', 0
gn_prefetch:    db 'PREFETCH', 0
gn_pavgusb:     db 'PAVGUSB', 0
gn_pmulhrw:     db 'PMULHRW', 0
gn_pi2fd:       db 'PI2FD', 0
gn_pf2id:       db 'PF2ID', 0
gn_pfadd:       db 'PFADD', 0
gn_pfsub:       db 'PFSUB', 0
gn_pfsubr:      db 'PFSUBR', 0
gn_pfmul:       db 'PFMUL', 0
gn_pfacc:       db 'PFACC', 0
gn_pfcmpeq:     db 'PFCMPEQ', 0
gn_pfcmpge:     db 'PFCMPGE', 0
gn_pfcmpgt:     db 'PFCMPGT', 0
gn_pfmin:       db 'PFMIN', 0
gn_pfmax:       db 'PFMAX', 0
gn_pfrcp:       db 'PFRCP', 0
gn_pfrcpit:     db 'PFRCPIT', 0
gn_pfrsqrt:     db 'PFRSQRT', 0
gn_pfrsqit:     db 'PFRSQIT', 0
gn_allregs:     db 'ALLREGS', 0
gn_addrmode:    db 'ADDRMODE', 0
gn_x87state:    db 'X87STATE', 0
gn_cr0_ts:      db 'CR0_TS', 0

gn_pi2fw:       db 'PI2FW', 0
gn_pf2iw:       db 'PF2IW', 0
gn_pfnacc:      db 'PFNACC', 0
gn_pfpnacc:     db 'PFPNACC', 0
gn_pswapd:      db 'PSWAPD', 0

base_name_table:
    dw gn_femms, gn_prefetch, gn_pavgusb, gn_pmulhrw
    dw gn_pi2fd, gn_pf2id, gn_pfadd, gn_pfsub
    dw gn_pfsubr, gn_pfmul, gn_pfacc, gn_pfcmpeq
    dw gn_pfcmpge, gn_pfcmpgt, gn_pfmin, gn_pfmax
    dw gn_pfrcp, gn_pfrcpit, gn_pfrsqrt, gn_pfrsqit
    dw gn_allregs, gn_addrmode, gn_x87state, gn_cr0_ts
    dw 0

ext_name_table:
    dw gn_pi2fw, gn_pf2iw, gn_pfnacc, gn_pfpnacc, gn_pswapd
    dw 0

; Subtest Names (for failure diagnostics)
tn_femms_ftw:   db 'FEMMS.ftw', 0
tn_prf_16:      db 'PREFETCH.m16', 0
tn_prf_32:      db 'PREFETCH.m32', 0
tn_prfw_16:     db 'PREFETCHW.m16', 0
tn_prfw_32:     db 'PREFETCHW.m32', 0
tn_pavg_rr:     db 'PAVGUSB.rr', 0
tn_pavg_m16:    db 'PAVGUSB.m16', 0
tn_pavg_m32:    db 'PAVGUSB.m32', 0
tn_pavg_self:   db 'PAVGUSB.self', 0
tn_pmul_rr:     db 'PMULHRW.rr', 0
tn_pmul_m16:    db 'PMULHRW.m16', 0
tn_pmul_m32:    db 'PMULHRW.m32', 0
tn_pmul_self:   db 'PMULHRW.self', 0
tn_pi2fd_rr:    db 'PI2FD.rr', 0
tn_pi2fd_m16:   db 'PI2FD.m16', 0
tn_pi2fd_m32:   db 'PI2FD.m32', 0
tn_pi2fd_self:  db 'PI2FD.self', 0
tn_pf2id_rr:    db 'PF2ID.rr', 0
tn_pf2id_m16:   db 'PF2ID.m16', 0
tn_pf2id_m32:   db 'PF2ID.m32', 0
tn_pf2id_sat:   db 'PF2ID.sat', 0
tn_pfadd_rr:    db 'PFADD.rr', 0
tn_pfadd_m16:   db 'PFADD.m16', 0
tn_pfadd_m32:   db 'PFADD.m32', 0
tn_pfadd_self:  db 'PFADD.self', 0
tn_pfsub_rr:    db 'PFSUB.rr', 0
tn_pfsub_m16:   db 'PFSUB.m16', 0
tn_pfsub_m32:   db 'PFSUB.m32', 0
tn_pfsub_self:  db 'PFSUB.self', 0
tn_pfsubr_rr:   db 'PFSUBR.rr', 0
tn_pfsubr_m16:  db 'PFSUBR.m16', 0
tn_pfsubr_m32:  db 'PFSUBR.m32', 0
tn_pfsubr_self: db 'PFSUBR.self', 0
tn_pfmul_rr:    db 'PFMUL.rr', 0
tn_pfmul_m16:   db 'PFMUL.m16', 0
tn_pfmul_m32:   db 'PFMUL.m32', 0
tn_pfmul_self:  db 'PFMUL.self', 0
tn_pfacc_rr:    db 'PFACC.rr', 0
tn_pfacc_m16:   db 'PFACC.m16', 0
tn_pfacc_m32:   db 'PFACC.m32', 0
tn_pfacc_self:  db 'PFACC.self', 0
tn_cmpeq_rr:    db 'PFCMPEQ.rr', 0
tn_cmpeq_z:     db 'PFCMPEQ.zero', 0
tn_cmpeq_m16:   db 'PFCMPEQ.m16', 0
tn_cmpge_rr:    db 'PFCMPGE.rr', 0
tn_cmpge_z:     db 'PFCMPGE.zero', 0
tn_cmpge_m16:   db 'PFCMPGE.m16', 0
tn_cmpgt_rr:    db 'PFCMPGT.rr', 0
tn_cmpgt_z:     db 'PFCMPGT.zero', 0
tn_cmpgt_m16:   db 'PFCMPGT.m16', 0
tn_pfmin_rr:    db 'PFMIN.rr', 0
tn_pfmin_z:     db 'PFMIN.zero', 0
tn_pfmin_m16:   db 'PFMIN.m16', 0
tn_pfmax_rr:    db 'PFMAX.rr', 0
tn_pfmax_z:     db 'PFMAX.zero', 0
tn_pfmax_m16:   db 'PFMAX.m16', 0
tn_pfrcp_2:     db 'PFRCP.2', 0
tn_pfrcp_3:     db 'PFRCP.3', 0
tn_pfrcp_n4:    db 'PFRCP.n4', 0
tn_pfrcp_self:  db 'PFRCP.self', 0
tn_pfrcp_pz:    db 'PFRCP.pzero', 0
tn_pfrcp_nz:    db 'PFRCP.nzero', 0
tn_rcpit_3:     db 'PFRCPIT.3', 0
tn_rcpit_7:     db 'PFRCPIT.7', 0
tn_rcpit_n3:    db 'PFRCPIT.n3', 0
tn_rcpit_mem:   db 'PFRCPIT.mem', 0
tn_rsqrt_4:     db 'PFRSQRT.4', 0
tn_rsqrt_2:     db 'PFRSQRT.2', 0
tn_rsqrt_n4:    db 'PFRSQRT.n4', 0
tn_rsqrt_self:  db 'PFRSQRT.self', 0
tn_rsqrt_pz:    db 'PFRSQRT.pzero', 0
tn_rsqrt_nz:    db 'PFRSQRT.nzero', 0
tn_rsqit_2:     db 'PFRSQIT.2', 0
tn_rsqit_3:     db 'PFRSQIT.3', 0
tn_rsqit_5m:    db 'PFRSQIT.5m', 0
tn_allregs:     db 'ALLREGS.mm0-7', 0
tn_ea_disp8:    db 'ADDR.disp8', 0
tn_ea_bpdi:     db 'ADDR.bpdi', 0
tn_ea_sib32:    db 'ADDR.sib32', 0
tn_ea_es:       db 'ADDR.es_seg', 0
tn_ea_unalign:  db 'ADDR.unalign', 0
tn_x87_enter:   db 'X87STATE.enter', 0
tn_ts_pfadd:    db 'CR0_TS.pfadd', 0
tn_ts_femms:    db 'CR0_TS.femms', 0
tn_ts_clear:    db 'CR0_TS.clear', 0
tn_pi2fw_rr:    db 'PI2FW.rr', 0
tn_pi2fw_m16:   db 'PI2FW.m16', 0
tn_pi2fw_m32:   db 'PI2FW.m32', 0
tn_pi2fw_self:  db 'PI2FW.self', 0
tn_pf2iw_rr:    db 'PF2IW.rr', 0
tn_pf2iw_sat:   db 'PF2IW.sat', 0
tn_pf2iw_m32:   db 'PF2IW.m32', 0
tn_pf2iw_self:  db 'PF2IW.self', 0
tn_pfnacc_rr:   db 'PFNACC.rr', 0
tn_pfnacc_m16:  db 'PFNACC.m16', 0
tn_pfnacc_m32:  db 'PFNACC.m32', 0
tn_pfnacc_self: db 'PFNACC.self', 0
tn_pfpnacc_rr:  db 'PFPNACC.rr', 0
tn_pfpnacc_m16: db 'PFPNACC.m16', 0
tn_pfpnacc_m32: db 'PFPNACC.m32', 0
tn_pfpnacc_self: db 'PFPNACC.self', 0
tn_pswapd_rr:   db 'PSWAPD.rr', 0
tn_pswapd_m16:  db 'PSWAPD.m16', 0
tn_pswapd_m32:  db 'PSWAPD.m32', 0
tn_pswapd_self: db 'PSWAPD.self', 0

; =============================================================================
; Runtime State & Failure Log Buffer
; =============================================================================
boot_drive:     db 0
serial_ok:      db 0
force_all:      db 0
grid_col:       db 0
fault_code:     db 0
has_cpuid:      db 0
has_mmx:        db 0
has_3dnow:      db 0
has_3dnowext:   db 0
has_mmxext:     db 0
has_prefetch:   db 0

fault_resume_ip: dw 0
cur_group_name:  dw 0
cur_group_fails: dw 0
groups_total:    dw 0
groups_passed:   dw 0
groups_failed:   dw 0
groups_skipped:  dw 0
sub_total:       dw 0
sub_passed:      dw 0
sub_failed:      dw 0
fail_log_pos:    dw 0

old_int6:       dd 0
old_int7:       dd 0
saved_cr0:      dd 0
max_ext_leaf:   dd 0

cpu_vendor:     times 16 db 0
cpu_brand:      times 52 db 0

fail_log_buf:   times FAIL_LOG_MAX db 0
