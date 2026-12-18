; ****************************************************************************
; MiSTer2MEGA65 (M2M) QNICE ROM
;
; Test program and development testbed for CRTROM_INIT in crts-and-roms.asm:
; parsing of the automatically loaded ROMs (C_CRTROMS_AUTO in globals.vhd).
;
; The testbed fakes the SysInfo window (device M2M$SYS_INFO, 4k window
; M2M$SYS_CRTSANDROMS) by writing a C_CRTROMS_AUTO table to 0x7000, runs the
; production code of CRTROM_INIT and prints the parsed records. The table mixes
; HyperRAM entries and QNICE device entries, like the Rastan core does.
;
; Assemble and run it in the QNICE emulator using batch mode:
;    cd CORE/m2m-rom && ./make_rom.sh       (generates the included globals.asm)
;    cd ../../M2M/rom && ../QNICE/assembler/asm crtrom_test.asm
;    ../QNICE/emulator/qnice -b 0x8000 ../QNICE/monitor/monitor.out \
;                            crtrom_test.out < /dev/null
;
; Expected output (dev, 4k window, mode, name offset per auto-load ROM):
;    ROM 0000: 0004 0200 0003 0000
;    ROM 0001: 0004 0260 0003 0004
;    ROM 0002: 0100 0000 0003 0008
;    ROM 0003: 0004 0270 0003 000C
;    ROM 0004: 0101 0000 0003 0010
;    DONE
; Before the fix, HyperRAM entries ended in "FATAL" (illegal entry type).
;
; done in 2026 and licensed under GPL v3
; ****************************************************************************

#include "../../M2M/QNICE/dist_kit/sysdef.asm"
#include "../../M2M/QNICE/dist_kit/monitor.def"
#include "sysdef.asm"

                .ORG    0x8000

                MOVE    STR_TITLE, R8
                SYSCALL(puts, 1)

                ; fake SysInfo window: no manual ROMs, TB_NUM auto-load ROMs
                MOVE    CRTROM_MAN_NUM_A, R0
                MOVE    0, @R0
                MOVE    CRTROM_AUT_NUM_A, R0
                MOVE    TB_NUM, @R0

                MOVE    TB_TABLE, R8            ; records -> 0x7200
                MOVE    CRTROM_AUT_BUFFERS, R9
                MOVE    TB_TABLE_END, R10
                SUB     R8, R10
                SYSCALL(memcpy, 1)

                MOVE    TB_NAMES, R8            ; file names -> 0x7300
                MOVE    CRTROM_AUT_FILES, R9
                MOVE    TB_NAMES_END, R10
                SUB     R8, R10
                SYSCALL(memcpy, 1)

                RSUB    CRTROM_INIT, 1

                ; print the parsed records
                XOR     R0, R0
TB_PRINT        MOVE    STR_ROM, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puthex, 1)
                MOVE    STR_COLON, R8
                SYSCALL(puts, 1)
                MOVE    CRTROM_AUT_DEV, R1
                RSUB    TB_PUTREC, 1
                MOVE    CRTROM_AUT_4KS, R1
                RSUB    TB_PUTREC, 1
                MOVE    CRTROM_AUT_MOD, R1
                RSUB    TB_PUTREC, 1
                MOVE    CRTROM_AUT_NAM, R1
                RSUB    TB_PUTREC, 1
                SYSCALL(crlf, 1)
                ADD     1, R0
                CMP     TB_NUM, R0
                RBRA    TB_PRINT, !Z

                MOVE    STR_DONE, R8
                SYSCALL(puts, 1)
                SYSCALL(exit, 1)

; print " " and word R0 of the array at R1
TB_PUTREC       MOVE    TB_STR_SPACE, R8
                SYSCALL(puts, 1)
                ADD     R0, R1
                MOVE    @R1, R8
                SYSCALL(puthex, 1)
                RET

; ----------------------------------------------------------------------------
; Stubs for the Shell environment that CRTROM_INIT does not use here
; ----------------------------------------------------------------------------

FATAL           MOVE    R8, R0
                MOVE    STR_FATAL, R8
                SYSCALL(puts, 1)
                MOVE    R0, R8
                SYSCALL(puts, 1)
                MOVE    STR_CODE, R8
                SYSCALL(puts, 1)
                MOVE    R9, R8
                SYSCALL(puthex, 1)
                SYSCALL(crlf, 1)
                SYSCALL(exit, 1)

LOG_STR         RET
WAIT_FOR_SD     RET
; screen routines used by the ROM loading screen (not called by CRTROM_INIT)
FRAME_FULLSCR   RET
SCR$GOTOXY      RET
SCR$OSM_M_ON    RET
SCR$OSM_OFF     RET
SCR$PRINTSTR    RET
SCR$PRINTSTRXY  RET
OPTM_IR_GROUPS  .EQU    0

; ----------------------------------------------------------------------------
; Test data: same layout as C_CRTROMS_AUTO in globals.vhd
; (type, device id or 4k window, mandatory/optional, file name offset)
; ----------------------------------------------------------------------------

TB_NUM          .EQU    5

TB_TABLE        .DW     0x0001, 0x0200, 0x0003, 0x0000      ; HyperRAM
                .DW     0x0001, 0x0260, 0x0003, 0x0004      ; HyperRAM
                .DW     0x0000, 0x0100, 0x0003, 0x0008      ; QNICE device
                .DW     0x0001, 0x0270, 0x0003, 0x000C      ; HyperRAM
                .DW     0x0000, 0x0101, 0x0003, 0x0010      ; QNICE device
                .DW     0xEEEE
TB_TABLE_END    .DW     0

TB_NAMES        .ASCII_W "/r0"
                .ASCII_W "/r1"
                .ASCII_W "/r2"
                .ASCII_W "/r3"
                .ASCII_W "/r4"
TB_NAMES_END    .DW     0

STR_TITLE       .ASCII_W "CRTROM_INIT auto-load parsing test\n"
STR_ROM         .ASCII_W "ROM "
STR_COLON       .ASCII_W ":"
TB_STR_SPACE       .ASCII_W " "
STR_DONE        .ASCII_W "DONE\n"
STR_FATAL       .ASCII_W "FATAL: "
STR_CODE        .ASCII_W " code "

#include "crts-and-roms.asm"
#include "strings.asm"
#include "../../CORE/m2m-rom/shell_fh_ptrs.asm"

                .ORG    0xD000
#include "shell_vars.asm"
