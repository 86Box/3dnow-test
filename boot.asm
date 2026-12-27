; =============================================================================
; boot.asm - 512-byte 1.44MB Floppy Boot Sector for 3DNow! Test Suite
; Loads Stage 2 from LBA 1..STAGE2_SECTORS into 0000:8000 and jumps to it.
; =============================================================================
bits 16
org 0x7C00

%ifndef STAGE2_SECTORS
%define STAGE2_SECTORS 32
%endif

; -----------------------------------------------------------------------------
; Standard 1.44MB FAT12 BIOS Parameter Block (BPB)
; -----------------------------------------------------------------------------
    jmp short boot_start
    nop

bpb_oem:            db '3DNOWTST'       ; 8 bytes
bpb_bytes_per_sec:  dw 512
bpb_sec_per_clus:   db 1
bpb_reserved_sec:   dw 64               ; Reserved area for boot + Stage 2
bpb_num_fats:       db 2
bpb_root_entries:   dw 224
bpb_total_sec16:    dw 2880             ; 1.44MB = 80 * 2 * 18 sectors
bpb_media:          db 0xF0             ; 3.5" 1.44MB floppy
bpb_sec_per_fat:    dw 9
bpb_sec_per_track:  dw 18
bpb_num_heads:      dw 2
bpb_hidden_sec:     dd 0
bpb_total_sec32:    dd 0
ebpb_drive_num:     db 0x00
ebpb_reserved1:     db 0x00
ebpb_boot_sig:      db 0x29
ebpb_vol_id:        dd 0x3D4E0001
ebpb_vol_label:     db '3DNOW TEST '    ; 11 bytes
ebpb_fs_type:       db 'FAT12   '       ; 8 bytes

; -----------------------------------------------------------------------------
; Bootloader entry point
; -----------------------------------------------------------------------------
boot_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7C00
    sti

    jmp 0x0000:.canonical_cs
.canonical_cs:
    mov [boot_drive], dl

    ; Set 80x25 16-color text mode (clears screen)
    mov ax, 0x0003
    int 0x10

    mov si, msg_loading
    call print_str

    ; Load STAGE2_SECTORS sectors starting at LBA 1 to 0000:8000 (ES=0x0800, BX=0)
    mov word [cur_lba], 1
    mov word [cur_seg], 0x0800
    mov cx, STAGE2_SECTORS

.load_loop:
    push cx
    call read_one_sector
    jc disk_error

    inc word [cur_lba]
    add word [cur_seg], 0x0020          ; Advance ES by 512 bytes (32 paragraphs)
    pop cx
    loop .load_loop

    ; Restore clean segments and DL, then jump to Stage 2 at 0000:8000
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov dl, [boot_drive]
    jmp 0x0000:0x8000

; -----------------------------------------------------------------------------
; read_one_sector: Reads 1 sector at [cur_lba] into [cur_seg]:0000
; Returns CF=0 on success, CF=1 on failure after 3 retries.
; -----------------------------------------------------------------------------
read_one_sector:
    mov di, 3                           ; Retry counter
.retry:
    ; Convert LBA to CHS for 18 sectors/track, 2 heads:
    ;   temp   = LBA / 18
    ;   sector = (LBA % 18) + 1
    ;   head   = temp & 1
    ;   cyl    = temp >> 1
    mov ax, [cur_lba]
    xor dx, dx
    div word [bpb_sec_per_track]        ; AX = track, DX = sector - 1
    mov cl, dl
    inc cl                              ; CL = 1..18
    mov dh, al
    and dh, 1                           ; DH = head (0 or 1)
    shr ax, 1
    mov ch, al                          ; CH = cylinder (0..79)

    mov ax, [cur_seg]
    mov es, ax
    xor bx, bx

    mov dl, [boot_drive]
    mov ax, 0x0201                      ; AH=02h (Read), AL=1 sector
    int 0x13
    jnc .done

    ; Reset floppy controller and retry
    xor ax, ax
    mov dl, [boot_drive]
    int 0x13

    dec di
    jnz .retry
    stc
.done:
    ret

disk_error:
    xor ax, ax
    mov ds, ax
    mov si, msg_err
    call print_str
.halt:
    cli
    hlt
    jmp .halt

print_str:
    push ax
    push bx
.next:
    lodsb
    test al, al
    jz .done
    mov ah, 0x0E
    xor bx, bx
    mov bl, 0x07
    int 0x10
    jmp .next
.done:
    pop bx
    pop ax
    ret

boot_drive: db 0
cur_lba:    dw 0
cur_seg:    dw 0

msg_loading: db 'Loading 3DNow! Test Suite...', 13, 10, 0
msg_err:     db 'Floppy read error! System halted.', 13, 10, 0

times 510 - ($ - $$) db 0
dw 0xAA55
