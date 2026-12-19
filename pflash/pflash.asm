;===========================================================================
; PFLASH.COM - PICO9918 Flash Utility v0.3
; Created by GTAMP (c) 2026
;
; This is AI generated code. No warranty. Use at own risk.
;
; DESCRIPTION:
;   A CP/M utility to flash UF2 firmware files to the PICO9918 VDP, the
;   original (RP2040) and the PRO (RP2350). Without a file it shows which
;   video chip is in the computer and the version it runs.
;
; ASSEMBLY:
;   sjasmplus pflash.asm --raw=pflash.com
;
; USAGE:
;   A>PFLASH                         Show the video chip and its version
;   A>PFLASH <filename.uf2> [/S] [/Pxx]
;   /S   : Check only the first 10 blocks of the file first. Quicker, but a file that is cut off or
;          damaged further on is only found out when the old firmware is erased
;   /Pxx : VDP data port in hex (A0 if not given), xx+1 is its control port
;
; v0.3:
;   - PICO9918 PRO. Since v1.1.0 one UF2 file has the firmware for both
;     boards, the original's first. Each board takes only its own blocks
;     and answers "bad header" to the others, so only those are sent.
;   - Shows an F18A's or a PICO9918's version, and the file's.
;   - The screen stays on, also with 80 columns. The VRAM the blocks go through is put back.
;   - Checks every field the firmware checks, and that no block is missing,
;     before anything is erased. A short file is no longer a success.
;   - No endless wait if the card does not answer. Try again after an error.
;
; Don't contact visrealm for support with this third party tool
;
; You can reflash using the USB cable if something goes wrong
;
; https://gtamp.com/nabu
; https://github.com/visrealm/pico9918/

; --- CP/M ---
WBOOT       EQU     0x0000      ; Warm boot entry
BDOS        EQU     0x0005      ; BDOS function caller
FCB1        EQU     0x005C      ; Default File Control Block
TAIL        EQU     0x0080      ; Command line parameter buffer
F_CONIN     EQU     1           ; Console input (wait for key)
F_CONOUT    EQU     2           ; Console output
F_PRTSTR    EQU     9           ; Print string (ending in $)
F_OPENF     EQU     15          ; Open file
F_CLOSEF    EQU     16          ; Close file
F_READSEQ   EQU     20          ; Read sequential record (128 bytes)
F_SETDMA    EQU     26          ; Set DMA address
CR          EQU     0x0D
LF          EQU     0x0A

; --- PICO9918 ---
SR_ID       EQU     1           ; Status register 1: E0h F18A, E8h PICO9918
SR_FLASH    EQU     2           ; 2: flash status
SR_CONF     EQU     12          ; 12: the setting register 58 selects
SR_VER      EQU     14          ; 14: F18A version
FL_BUSY     EQU     0x80        ; bit 7: operation in progress
FL_ERR      EQU     0x1C        ; bits 4-2: error code (0 = OK)
CONF_MODEL  EQU     0           ; Settings: 1 RP2040, 2 RP2350
CONF_HW     EQU     1           ; board version
CONF_SW     EQU     2           ; firmware major and minor
CONF_PATCH  EQU     3           ; firmware patch
CONF_PRE    EQU     7           ; firmware alpha, beta, rc (since v1.3.0)

VRAM_ADDR   EQU     0x3000      ; Where a block goes (256 byte boundary). Not on the screen: Cloud CP/M
                                ; has that at 0800h (40 columns) or 1000h (80 columns)
SPR_ADDR    EQU     0x3F80      ; An empty sprite table
STAGE_LEN   EQU     292         ; 32 header, 256 data, 4 end magic

CLOUD_COLOR EQU     0xFF25      ; Cloud CP/M's BIOS keeps register 7 here

TITLE_LEN   EQU     8           ; of the title's first word, "PICO9918"

K_NONE      EQU     0           ; v_kind
K_F18A      EQU     1
K_PICO      EQU     2

            ORG     0x0100

;===========================================================================
main:
    LD      (v_ccp), SP             ; to go back without a warm boot
    LD      SP, stack_top
    LD      DE, s_banner : CALL prt
    CALL    parse_tail              ; before the first SETDMA: it is at 80h

    CALL    find_screen
    CALL    hide_sprites
    CALL    identify
    CALL    show_card

    LD      A, (FCB1+1)
    CP      ' ' : JP Z, no_file
    CP      '/' : JR Z, no_file

    LD      A, (v_kind) : CP K_PICO
    LD      DE, s_notpico : JP NZ, quit_msg
    LD      A, (v_model) : DEC A : CP 2
    LD      DE, s_nomodel : JP NC, quit_msg

    ; The family of this board's blocks: 56h RP2040, 59h RP2350
    OR      A : LD A, 0x56 : JR Z, .fam
    LD      A, 0x59
.fam:
    LD      (d_family), A

    CALL    check_file
    CALL    show_file

    LD      DE, s_warn : CALL prt
.ask:
    LD      C, F_CONIN : CALL BDOS : AND 0x5F
    CP      'N' : JP Z, quit
    CP      3 : JP Z, quit
    CP      'Y' : JR NZ, .ask

.again:
    CALL    flash_file
    JR      C, .failed
    LD      DE, s_done : JR quit_msg

.failed:                            ; DE = why
    PUSH    DE
    LD      DE, s_ferr : CALL prt
    POP     DE : CALL prt
    LD      A, (v_erased) : OR A
    LD      DE, s_unchanged : JR Z, .retry
    LD      DE, s_keepon
.retry:
    CALL    prt
    LD      DE, s_retry : CALL prt
.key:
    LD      C, F_CONIN : CALL BDOS : AND 0x5F
    CP      'N' : JR Z, quit
    CP      'Y' : JR NZ, .key
    JR      .again

no_file:
    LD      DE, s_usage
quit_msg:
    CALL    prt
quit:
    LD      A, (v_open) : OR A
    LD      DE, FCB1 : LD C, F_CLOSEF : CALL NZ, BDOS
    ; Lock the extra registers again, as they were. Firmware before v1.3.0 cannot, so this does not
    ; end in a warm boot: the BIOS could set the screen's address as it does on a locked one.
    LD      A, (v_kind) : OR A : JR Z, .tms
    XOR     A : LD B, 57 : CALL write_vreg_di
.tms:
    LD      SP, (v_ccp)
    RET

;===========================================================================
; The command line: /S and /Pxx
;===========================================================================
parse_tail:
    LD      HL, TAIL
    LD      E, (HL)                 ; Make sure it ends in a 0
    LD      D, 0
    INC     HL : PUSH HL
    ADD     HL, DE : LD (HL), 0
    POP     HL
.next:
    LD      A, (HL) : OR A : RET Z
    INC     HL
    CP      '/' : JR NZ, .next
    LD      A, (HL) : OR A : RET Z
    AND     0x5F
    CP      'S' : JR NZ, .p
    LD      (v_skip), A
    JR      .next
.p:
    CP      'P' : JR NZ, .next
    INC     HL
    CALL    hex_digit : JR C, .next
    ADD     A, A : ADD A, A : ADD A, A : ADD A, A
    LD      B, A
    INC     HL
    CALL    hex_digit : JR C, .next
    OR      B
    LD      (v_vdp_d), A
    INC     A : LD (v_vdp_c), A
    JR      .next

; The hex digit at (HL), carry if it is none
hex_digit:
    LD      A, (HL)
    SUB     '0' : RET C
    CP      10 : CCF : RET NC
    AND     0xDF                    ; a-f as A-F ('A' - '0' = 11h)
    SUB     0x11 : RET C
    ADD     A, 10
    CP      16 : CCF : RET

;===========================================================================
; The video chip
;===========================================================================
; An unlocked F18A or PICO9918 shows sprites in the text modes too: those an earlier program left in
; the VRAM. So the sprite table is an empty one from here on. Programs with sprites set their own.
hide_sprites:
    DI
    LD      A, (v_vdp_c) : LD C, A
    IN      A, (C)
    LD      A, SPR_ADDR & 0xFF : OUT (C), A
    LD      A, (SPR_ADDR >> 8) | 0x40 : OUT (C), A
    CALL    short_wait
    LD      A, (v_vdp_d) : LD C, A
    LD      A, 0xD0 : OUT (C), A    ; row D0h: no sprites from here
    CALL    short_wait
    LD      A, SPR_ADDR >> 7 : LD B, 5 : CALL write_vreg
    EI
    RET

; Where the text screen is, from our title on it, to v_name as register 2 (FFh: not known).
; With 80 columns a locked F18A or PICO9918 looks only at bits 2-3 of register 2, an unlocked one
; at bits 0-3. Cloud CP/M has 07h there for 1000h, so the unlock would move the screen to 1C00h:
; all text gone, and what was in the VRAM there instead. With 04h both have it at 1000h.
find_screen:
    LD      A, 0xFF : LD (v_name), A
    DI
    LD      A, (v_vdp_c) : LD C, A
    IN      A, (C)
    XOR     A : OUT (C), A : OUT (C), A
    CALL    short_wait
    LD      A, (v_vdp_d) : LD C, A
    LD      DE, 0                   ; address
    LD      HL, s_title
.byte:
    IN      A, (C)
    CP      (HL) : JR Z, .same
    LD      HL, s_title             ; its first letter is not in it again
    CP      (HL) : JR NZ, .next
.same:
    INC     HL
    LD      A, (HL) : CP ' ' : JR Z, .found
.next:
    INC     DE
    LD      A, D : CP 0x40 : JR NZ, .byte
    EI : RET
.found:
    EI
    LD      HL, -(TITLE_LEN - 1) : ADD HL, DE
    LD      A, H : RRCA : RRCA : AND 0x0C : LD C, A ; bits 12-13 as register 2 has them
    ; At the start of one of the 24 rows of 80? (Never so on a 40 column screen that is elsewhere)
    LD      A, H : AND 0x0F : LD H, A
    LD      B, 24
    LD      DE, 80
.row:
    LD      A, H : OR L : JR Z, .yes
    OR      A : SBC HL, DE : RET C
    DJNZ    .row
    RET
.yes:
    LD      A, C : LD (v_name), A
    RET

; On a TMS9918A the unlock is a write to register 1, status selects are writes to register 7
; and the setting selects would be writes to register 2. So the settings are only asked of a
; PICO9918, and registers 1 and 7 are written again if it is none.
identify:
    XOR     A : LD (v_kind), A
    LD      B, 3                    ; tries
.try:
    PUSH    BC
    DI
    CALL    unlock
    LD      A, SR_ID : CALL read_status
    LD      (v_id), A
    CALL    status0
    EI
    POP     BC
    AND     0xF0 : CP 0xE0 : JR Z, .f18a
    DJNZ    .try
    LD      A, 0xD2 : LD B, 1 : CALL write_vreg_di  ; text, as Cloud CP/M's BIOS has it
    LD      A, (CLOUD_COLOR) : LD C, A
    RRCA : RRCA : RRCA : RRCA : CP C
    LD      A, C : JR NZ, .color
    LD      A, 0xF4                 ; not a color to read text in: white on blue
.color:
    LD      B, 7 : JP write_vreg_di
.f18a:
    LD      A, 1 : LD (v_kind), A   ; from here unlock keeps the screen where it is
    DI
    CALL    set_name
    LD      A, SR_VER : CALL read_status
    LD      (v_f18ver), A
    LD      C, K_F18A
    LD      A, (v_id) : AND 0xF8 : CP 0xE8 : JR NZ, .done
    LD      A, CONF_MODEL : CALL read_conf : LD (v_model), A
    LD      A, CONF_HW    : CALL read_conf : LD (v_hw), A
    LD      A, CONF_SW    : CALL read_conf : LD (v_sw), A
    LD      A, CONF_PATCH : CALL read_conf : LD (v_patch), A
    LD      A, CONF_PRE   : CALL read_conf : LD (v_pre), A
    LD      C, K_PICO
.done:
    LD      A, C : LD (v_kind), A
    CALL    status0
    EI
    RET

show_card:
    LD      DE, s_port : CALL prt
    LD      A, (v_vdp_d) : CALL prt_hex
    LD      DE, s_video : CALL prt
    LD      A, (v_kind)
    OR      A : LD DE, s_tms : JP Z, prt
    CP      K_PICO : JR Z, .pico
    LD      DE, s_f18a : CALL prt
    LD      A, (v_f18ver) : CALL prt_ver
    JP      crlf
.pico:
    LD      DE, s_pico : CALL prt
    LD      A, (v_model) : CP 2 : JR NZ, .board
    LD      DE, s_pro : CALL prt
.board:
    LD      DE, s_board : CALL prt
    LD      A, (v_hw) : CALL prt_ver
    LD      DE, s_fw : CALL prt
    LD      A, (v_sw) : CALL prt_ver
    LD      A, '.' : CALL prt_ch
    LD      A, (v_patch) : CALL prt_u8
    ; Alpha, beta or rc: firmware before v1.3.0 has no such setting
    LD      A, (v_sw) : CP 0x13 : JR C, .compat
    LD      A, (v_pre) : LD C, A
    RLCA : RLCA : RLCA : AND 7
    LD      DE, s_alpha : DEC A : JR Z, .pre
    LD      DE, s_beta  : DEC A : JR Z, .pre
    LD      DE, s_rc    : DEC A : JR NZ, .compat
.pre:
    PUSH    BC : CALL prt : POP BC
    LD      A, C : AND 0x1F : CALL prt_u8
.compat:
    LD      DE, s_f18ver : CALL prt
    LD      A, (v_f18ver) : CALL prt_ver
    JP      crlf

; Setting A
read_conf:
    LD      B, 58 : CALL write_vreg
    LD      A, SR_CONF
; Status register A. A PICO9918 needs a few us to have it ready, and the first read can still be the one before.
read_status:
    LD      B, 15 : CALL write_vreg
    CALL    short_wait
    IN      A, (C)
    CALL    short_wait
    IN      A, (C)
    RET

; Status register 0 again, as the computer's interrupt expects. Keeps A, BC.
status0:
    PUSH    AF : PUSH BC
    XOR     A : LD B, 15 : CALL write_vreg
    POP     BC : POP AF
    RET

unlock:
    LD      A, (v_vdp_c) : LD C, A
    IN      A, (C)                  ; the control port's next byte is the first of two
    LD      A, 0x1C : LD B, 57 : CALL write_vreg
    LD      A, 0x1C : LD B, 57 : CALL write_vreg
    LD      A, (v_kind) : OR A : CALL NZ, set_name
; Some 100 us at 3.58 MHz. Keeps all but the flags.
short_wait:
    PUSH    BC
    LD      B, 24
    DJNZ    $
    POP     BC
    RET

; The screen's address, if find_screen found it
set_name:
    LD      A, (v_name) : CP 0xFF : RET Z
    LD      B, 2                    ; and on to write_vreg

; VDP register B = A. C = the control port after it.
write_vreg:
    PUSH    AF : LD A, (v_vdp_c) : LD C, A : POP AF
    OUT     (C), A
    LD      A, B : OR 0x80
    OUT     (C), A
    RET
write_vreg_di:
    DI : CALL write_vreg : EI
    RET

; The VRAM address VRAM_ADDR, B = 40h to write or 0 to read. C = the data port after it.
set_vram:
    LD      A, (v_vdp_c) : LD C, A
    IN      A, (C)
    LD      A, VRAM_ADDR & 0xFF : OUT (C), A
    LD      A, VRAM_ADDR >> 8 : OR B : OUT (C), A
    CALL    short_wait
    LD      A, (v_vdp_d) : LD C, A
    RET

;===========================================================================
; The file
;===========================================================================
; All of it, before anything is written: this board's blocks have to be there from the first
; to the last, each as the firmware will take it.
check_file:
    LD      DE, s_check : CALL prt
    CALL    file_open
    LD      DE, s_nofile : JP C, quit_msg
    LD      HL, 0 : LD (v_cur), HL : LD (v_total), HL : LD (v_read), HL
    XOR     A : LD (v_fver), A
    CALL    fver_start
.loop:
    ; Where our first block is: the flashing starts there. (The PRO's are in the file's second half.)
    LD      HL, (v_cur) : LD A, H : OR L : JR NZ, .read
    LD      HL, FCB1 : LD DE, b_fcb : LD BC, 36 : LDIR
.read:
    CALL    read_block : JR C, .eof
    LD      HL, (v_read) : INC HL : LD (v_read), HL
    LD      A, L : AND 15 : CALL Z, show_read
    CALL    check_magic
    LD      DE, s_errmagic : JP NZ, quit_msg
    CALL    check_family : JR NZ, .loop     ; the other board's
    LD      HL, (v_cur) : LD A, H : OR L : JR NZ, .fields
    LD      HL, (uf2_buf + 24) : LD (v_total), HL
.fields:
    CALL    check_fields
    LD      DE, s_errfile : JP NZ, quit_msg
    CALL    fver_block
    LD      HL, (v_cur) : INC HL : LD (v_cur), HL
    EX      DE, HL
    LD      HL, (v_total) : OR A : SBC HL, DE : RET Z
    LD      A, (v_skip) : OR A : JR Z, .loop
    LD      HL, 9 : SBC HL, DE : JR NC, .loop
    RET
.eof:
    LD      HL, (v_cur) : LD A, H : OR L
    LD      DE, s_errshort : JP NZ, quit_msg
    CALL    crlf
    LD      DE, s_errfam : CALL prt
    CALL    prt_board
    LD      DE, s_errfam2 : JP quit_msg

show_read:
    LD      A, CR : CALL prt_ch
    LD      DE, s_checking : CALL prt
    LD      HL, (v_read) : JP print_u16

show_file:
    LD      DE, s_file : CALL prt
    LD      A, (v_fver) : OR A : LD DE, s_nover : JR Z, .nover
    LD      A, 'v' : CALL prt_ch
    LD      HL, b_fver
.ver:
    LD      A, (HL) : OR A : JR Z, .board
    PUSH    HL : CALL prt_ch : POP HL
    INC     HL : JR .ver
.board:
    LD      DE, s_for
.nover:
    CALL    prt
    CALL    prt_board
    JP      crlf

prt_board:
    LD      DE, s_pico : CALL prt
    LD      A, (v_model) : CP 2 : RET NZ
    LD      DE, s_pro : JP prt

; The firmware's version is the first text in it that is just n.n.n, with perhaps a " A2" after
; it (the second is the Pico SDK's). b_fver gets it, ending in a 0, and v_fver is 1.
fver_start:
    LD      HL, b_fver : LD (v_fptr), HL
    XOR     A : LD (v_fstate), A
    RET
fver_block:
    LD      A, (v_fver) : OR A : RET NZ
    LD      DE, uf2_buf + 32
    LD      B, 0
.byte:
    LD      A, (DE) : INC DE
    LD      C, A
    LD      A, C
    OR      A : JR Z, .end
    LD      HL, (v_fptr)
    LD      A, L : CP (b_fver + 11) & 0xFF : JR Z, .clear
    LD      A, (v_fstate) : CP 0x80 : JR NC, .store  ; after the space: anything
    LD      A, C
    CP      ' ' : JR Z, .space
    CP      '.' : JR Z, .dot
    CP      '0' : JR C, .clear
    CP      '9' + 1 : JR NC, .clear
    JR      .store
.dot:
    LD      HL, b_fver : LD A, (v_fptr) : CP L : JR Z, .clear
    LD      HL, v_fstate : INC (HL)
    JR      .store
.space:
    LD      A, (v_fstate) : CP 2 : JR NZ, .clear
    LD      A, 0x82 : LD (v_fstate), A
.store:
    LD      HL, (v_fptr) : LD (HL), C : INC HL : LD (v_fptr), HL
    JR      .more
.end:
    LD      A, (v_fstate) : AND 0x7F : CP 2 : JR NZ, .clear
    LD      HL, (v_fptr) : DEC HL : LD A, (HL) : CP '.' : JR Z, .clear
    INC     HL : LD (HL), 0
    LD      A, 1 : LD (v_fver), A
    RET
.clear:
    XOR     A : LD (v_fstate), A
    LD      HL, b_fver : LD (v_fptr), HL
.more:
    DEC     B : JP NZ, .byte
    RET

;===========================================================================
; Flashing. Carry: it failed, DE = why.
;===========================================================================
flash_file:
    LD      DE, s_flashing : CALL prt
    XOR     A : LD (v_erased), A
    LD      HL, b_fcb : LD DE, FCB1 : LD BC, 36 : LDIR   ; the file is still open
    LD      HL, 0 : LD (v_cur), HL
.loop:
    CALL    read_block
    LD      DE, s_err_read : RET C
    CALL    check_magic
    LD      DE, s_err_read : SCF : RET NZ
    CALL    check_family : JR NZ, .loop
    CALL    check_fields
    LD      DE, s_err_read : SCF : RET NZ

    CALL    flash_block : RET C

    LD      HL, (v_cur) : INC HL : LD (v_cur), HL
    CALL    show_counter
    LD      HL, (v_total) : LD DE, (v_cur)
    OR      A : SBC HL, DE : JR NZ, .loop
    RET

flash_block:
    DI
    CALL    unlock                  ; in case the computer has locked it since
    XOR     A : LD B, 56 : CALL write_vreg  ; stop its GPU: it is "busy" as long as one left by a game runs
    ; Keep what is in the VRAM there: it can be on the screen
    LD      B, 0 : CALL set_vram
    LD      HL, b_save : LD DE, STAGE_LEN
.save:
    IN      A, (C) : LD (HL), A : INC HL
    DEC     DE : LD A, D : OR E : JR NZ, .save
    ; The block without its padding
    LD      B, 0x40 : CALL set_vram
    LD      HL, uf2_buf : LD DE, 288 : CALL vram_out
    LD      HL, uf2_buf + 508 : LD DE, 4 : CALL vram_out

    LD      A, (v_cur) : LD B, A : LD A, (v_cur+1) : OR B : JR NZ, .go
    INC     A : LD (v_erased), A    ; the first block erases the old firmware
.go:
    LD      A, 0xC0 | (VRAM_ADDR >> 8) : LD B, 63 : CALL write_vreg
    LD      A, SR_FLASH : CALL read_status

    ; Busy is set as register 63 is written. The first block's takes seconds. Some 30 s at most.
    LD      HL, 0 : LD E, 25
.poll:
    IN      A, (C)
    BIT     7, A : JR Z, .idle
    DEC     HL : LD A, H : OR L
    NOP : NOP : NOP : NOP
    JR      NZ, .poll
    DEC     E : JR NZ, .poll
    LD      A, 0x100 - 1            ; no answer
    JR      .result
.idle:
    IN      A, (C)                  ; twice, to be sure
    BIT     7, A : JR NZ, .poll
    AND     FL_ERR : RRCA : RRCA
.result:
    PUSH    AF
    CALL    status0
    LD      B, 0x40 : CALL set_vram
    LD      HL, b_save : LD DE, STAGE_LEN : CALL vram_out
    POP     AF
    EI
    OR      A : RET Z

    LD      DE, s_err_none : CP 0xFF : JR Z, .bad
    LD      DE, s_err_unk : CP 6 : JR NC, .bad
    CP      5 : JR Z, .refused
    CP      1 : JR NZ, .table
.refused:
    ; Refused as it was looked at: if it was the first, nothing is erased
    LD      HL, (v_cur) : LD E, A : LD A, H : OR L : LD A, E : JR NZ, .table
    XOR     A : LD (v_erased), A : LD A, E
.table:
    DEC     A : ADD A, A
    LD      E, A : LD D, 0
    LD      HL, err_tab : ADD HL, DE
    LD      E, (HL) : INC HL : LD D, (HL)
.bad:
    SCF
    RET

; DE bytes from HL to the data port in C
vram_out:
    LD      A, (HL) : OUT (C), A : INC HL
    DEC     DE : LD A, D : OR E : JR NZ, vram_out
    RET

;===========================================================================
; Files and UF2 blocks
;===========================================================================
file_open:
    LD      HL, FCB1 + 12 : LD B, 24 : XOR A
.clr:
    LD      (HL), A : INC HL : DJNZ .clr
    LD      DE, FCB1 : LD C, F_OPENF : CALL BDOS
    INC     A : JR Z, .none
    LD      (v_open), A             ; (not 0, and no carry)
    OR      A : RET
.none:
    SCF : RET

; The next 512 bytes of the file to uf2_buf. Carry: there are none.
read_block:
    LD      HL, uf2_buf : LD B, 4
.sector:
    PUSH    BC : PUSH HL
    EX      DE, HL : LD C, F_SETDMA : CALL BDOS
    LD      DE, FCB1 : LD C, F_READSEQ : CALL BDOS
    POP     HL : POP BC
    OR      A : JR NZ, .none
    LD      DE, 128 : ADD HL, DE
    DJNZ    .sector
    OR      A : RET
.none:
    SCF : RET

; Z: a UF2 block
check_magic:
    LD      HL, uf2_buf : LD DE, d_magic : LD B, 8 : CALL compare : RET NZ
    LD      HL, uf2_buf + 508 : LD DE, d_mend : LD B, 4 : JR compare

; Z: one for this board
check_family:
    LD      HL, uf2_buf + 28 : LD DE, d_family : LD B, 4
compare:
    LD      A, (DE) : CP (HL) : RET NZ
    INC     HL : INC DE : DJNZ compare
    RET

; Z: the next one, and what the PICO9918 takes: flags 2000h, 256 bytes, to 10000000h-1003FFFFh,
; block v_cur of v_total (under 1024)
check_fields:
    LD      HL, uf2_buf + 8 : LD DE, d_flags : LD B, 5 : CALL compare : RET NZ
    LD      A, (uf2_buf + 14) : CP 4 : JR NC, .nz
    LD      HL, uf2_buf + 15 : LD DE, d_size : LD B, 5 : CALL compare : RET NZ
    LD      HL, (uf2_buf + 20) : LD DE, (v_cur) : OR A : SBC HL, DE : RET NZ
    LD      HL, (uf2_buf + 22) : LD A, H : OR L : RET NZ
    LD      HL, (uf2_buf + 24) : LD DE, (v_total) : OR A : SBC HL, DE : RET NZ
    LD      A, D : OR E : JR Z, .nz
    LD      A, D : CP 4 : JR NC, .nz
    LD      HL, (uf2_buf + 26) : LD A, H : OR L
    RET
.nz:
    OR      1 : RET

;===========================================================================
; Output
;===========================================================================
show_counter:
    LD      A, CR : CALL prt_ch
    LD      HL, (v_cur)   : CALL print_u16
    LD      DE, s_of      : CALL prt
    LD      HL, (v_total) : JR print_u16

; 12h as 1.2 (each in decimal)
prt_ver:
    PUSH    AF
    RRCA : RRCA : RRCA : RRCA : AND 15 : CALL prt_u8
    LD      A, '.' : CALL prt_ch
    POP     AF : AND 15
prt_u8:
    LD      L, A : LD H, 0
; HL in decimal
print_u16:
    LD      B, 0
    LD      DE, 1000 : CALL .digit
    LD      DE, 100  : CALL .digit
    LD      DE, 10   : CALL .digit
    LD      A, L : ADD A, '0' : JR prt_ch
.digit:
    LD      A, '0' - 1
.sub:
    INC     A : OR A : SBC HL, DE : JR NC, .sub
    ADD     HL, DE
    CP      '0' : JR NZ, .out
    INC     B : DEC B : RET Z       ; no leading zeros
.out:
    LD      B, 1
    PUSH    HL : PUSH BC : CALL prt_ch : POP BC : POP HL
    RET

prt_hex:
    PUSH    AF
    RRCA : RRCA : RRCA : RRCA : CALL prt_nib
    POP     AF
prt_nib:
    AND     15 : ADD A, '0' : CP '9' + 1 : JR C, prt_ch
    ADD     A, 7
prt_ch:
    LD      E, A : LD C, F_CONOUT : JP BDOS

crlf:
    LD      DE, s_crlf
prt:
    LD      C, F_PRTSTR : JP BDOS

;===========================================================================
; Data & Strings (40 columns)
;===========================================================================
s_banner:   DB  CR, LF
s_title:    DB  "PICO9918 Flash v0.3 by GTAMP", CR, LF, "$"
s_usage:    DB  CR, LF, "Update: PFLASH file.uf2 [/S] [/Pxx]"
            DB  CR, LF, " /S   quick: checks only its first part"
            DB  CR, LF, " /Pxx VDP port in hex, A0 if not given", CR, LF, "$"
s_port:     DB  CR, LF, "VDP port: $"
s_video:    DB  CR, LF, "Video   : $"
s_tms:      DB  "no F18A or PICO9918 found", CR, LF, "$"
s_f18a:     DB  "F18A, version $"
s_pico:     DB  "PICO9918$"
s_pro:      DB  " PRO$"
s_board:    DB  ", board v$"
s_fw:       DB  CR, LF, "Firmware: v$"
s_alpha:    DB  " alpha$"
s_beta:     DB  " beta$"
s_rc:       DB  " rc$"
s_f18ver:   DB  CR, LF, "F18A    : version $"
s_notpico:  DB  CR, LF, "Only a PICO9918 can be updated.", CR, LF, "$"
s_nomodel:  DB  CR, LF, "Can't tell which board this is."
            DB  CR, LF, "Update it by USB.", CR, LF, "$"
s_check:    DB  CR, LF, "$"
s_checking: DB  "Checking the file: $"
s_file:     DB  CR, LF, "File    : $"
s_for:      DB  " for $"
s_nover:    DB  "firmware for $"
s_warn:     DB  CR, LF, "Don't turn it off during the update."
            DB  CR, LF, "It stops for some seconds at first."
            DB  CR, LF, "Proceed? (y/n): $"
s_flashing: DB  CR, LF, CR, LF, "Flashing", CR, LF, "$"
s_of:       DB  " of $"
s_done:     DB  CR, LF, CR, LF, "SUCCESS! Turn the computer off and on"
            DB  CR, LF, "to start the new firmware.", CR, LF, "$"
s_ferr:     DB  CR, LF, CR, LF, "ERROR: $"
s_unchanged:DB  CR, LF, "The old firmware is still there.$"
s_keepon:   DB  CR, LF, "The old firmware is erased. DON'T TURN"
            DB  CR, LF, "IT OFF, or it will need USB.$"
s_retry:    DB  CR, LF, "Try again from the start? (y/n): $"
s_crlf:     DB  CR, LF, "$"

s_nofile:   DB  "File not found.", CR, LF, "$"
s_errmagic: DB  CR, LF, "That is not a good UF2 file.", CR, LF, "$"
s_errfile:  DB  CR, LF, "The file is damaged, or too big for the"
            DB  CR, LF, "PICO9918. Nothing is changed.", CR, LF, "$"
s_errshort: DB  CR, LF, "The file is not complete. Nothing is"
            DB  CR, LF, "changed. Download it again.", CR, LF, "$"
s_errfam:   DB  "No firmware for a $"
s_errfam2:  DB  CR, LF, "in this file. Nothing is changed."
            DB  CR, LF, "The PRO needs v1.1.0 or newer.", CR, LF, "$"

; Errors of the flashing: status register 2's 1-5, then ours
s_err1:     DB  "Bad UF2 header$"
s_err2:     DB  "Block out of sequence$"
s_err3:     DB  "Firmware too big$"
s_err4:     DB  "Verify failed$"
s_err5:     DB  "Card is busy$"
s_err_unk:  DB  "Unknown error$"
s_err_none: DB  "The card does not answer$"
s_err_read: DB  "Can't read the file$"
err_tab:    DW  s_err1, s_err2, s_err3, s_err4, s_err5

d_magic:    DB  0x55, 0x46, 0x32, 0x0A, 0x57, 0x51, 0x5D, 0x9E
d_mend:     DB  0x30, 0x6F, 0xB1, 0x0A
d_flags:    DB  0x00, 0x20, 0x00, 0x00, 0x00    ; and the address's low byte
d_size:     DB  0x10, 0x00, 0x01, 0x00, 0x00    ; the address's high byte, and the size
d_family:   DB  0x56, 0xFF, 0x8B, 0xE4

v_vdp_d:    DB  0xA0
v_vdp_c:    DB  0xA1
v_skip:     DB  0
v_open:     DB  0

; Not in the file
VARS:
v_kind      EQU     VARS
v_id        EQU     VARS + 1
v_f18ver    EQU     VARS + 2
v_model     EQU     VARS + 3
v_hw        EQU     VARS + 4
v_sw        EQU     VARS + 5
v_patch     EQU     VARS + 6
v_pre       EQU     VARS + 7
v_erased    EQU     VARS + 8
v_fver      EQU     VARS + 9
v_fstate    EQU     VARS + 10
v_fptr      EQU     VARS + 11
v_cur       EQU     VARS + 13
v_total     EQU     VARS + 15
v_read      EQU     VARS + 17
b_fver      EQU     VARS + 19       ; 12
v_name      EQU     VARS + 31
v_ccp       EQU     VARS + 32
uf2_buf     EQU     VARS + 34
b_save      EQU     uf2_buf + 512
b_fcb       EQU     b_save + STAGE_LEN
stack_top   EQU     b_fcb + 36 + 256
