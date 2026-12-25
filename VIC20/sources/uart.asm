;------------------------------------------------------------------------------
; VIC-20 : UART routines placed over the KERNAL 901486-06
;
; Function:
;   Cartridge loader. If F1 is held during a reset, the CPU receives a cartridge
;   from the PC through the UART, writes it in $A000-$BFFF (and in the RAM for
;   the other half of a 16 KB game), then goes on with the normal reset: the
;   KERNAL finds the cartridge and starts it.
;   Without F1, the machine starts as usual, 0.3 s later.
;
;   Unexpanded VIC-20. If F3 is held during a reset, the expansion RAM is hidden:
;   the screen is at $1E00, as some programs need it. The cartridge already loaded
;   is started. A reset alone gives all the RAM back.
;
;   LOAD, VERIFY and SAVE (device 1, the default one). The PC takes the place of
;   the tape recorder: the KERNAL works as before, only the reading and the
;   writing of a tape block are replaced. The program is the one chosen on the
;   PC, the name given to LOAD is only displayed.
;
;   uart.mem is made from this file by asm_uart.py. HighMem loads it over
;   kernal.mem, which is not modified.
;
; Handshake (same as the Dragon 32):
;   The VIC-20 sends $AA, the PC answers with one byte. $AA asks for a byte, and
;   also tells that the previous one has been processed.
;
; Cartridge sent by the PC, each byte after its $AA:
;   length  2 bytes, low byte first      0 = end, the cartridge is started
;   address 2 bytes, low byte first      as in the .prg files
;   data    "length" bytes
;   ... then the next block, or the length 0
;
; Program sent by the PC for LOAD, each byte after its $AA:
;   header 192 bytes, as on a tape:
;            0      type: 1 = BASIC, loaded at the start of the BASIC memory
;                         3 = loaded at the start address
;            1-2    start address, low byte first
;            3-4    end address + 1, low byte first
;            5-20   name, completed with spaces
;            21-191 spaces
;   data   (end address + 1) - (start address) bytes
; The first byte can be sent before LOAD is typed: it is used without $AA.
;
; SAVE sends the same header, then the data, without $AA: the VIC-20 only waits
; for the UART. The PC must be ready before SAVE is typed.
;
; Color of the screen (cartridge):
;   blue                     waiting for the PC
;   blue / cyan              data received, changes every 256 bytes
;   red                      reception error (STOP bit): start again with a reset
;
; Use of F1: hold F1 for at least half a second, then press the reset without
; releasing F1. The reset clears the keyboard decoder: the key comes back with
; the repetition of the PS/2 keyboard, this is why F1 is tested during 0.3 s.
; F1 + reset, then reset alone, removes the cartridge.
; F3 must be held in the same way. It does not remove the cartridge.
;------------------------------------------------------------------------------

; UART registers
UART_CMD  = $9C00        ; bit 0 = 1 : the CPU can write in $A000-$BFFF
                         ; bit 1 = 1 : the expansion RAM is hidden
UART_STAT = $9C01        ; bit 7 = character received, bit 6 = STOP bit error,
                         ; bit 5 = a character can be sent
UART_RX   = $9C02        ; character received, the read clears bits 7 and 6
UART_TX   = $9C03        ; character to send

; VIC and VIA registers
VIC       = $9000
BORDER    = $900F        ; bits 2-0 = color of the border
VIA1_IER  = $911E
VIA2_PB   = $9120        ; keyboard columns, 0 = selected
VIA2_PA   = $9121        ; keyboard rows, 0 = key pressed
VIA2_DDRB = $9122
VIA2_DDRA = $9123
VIA2_IER  = $912E

; KERNAL
CARTTEST  = $FD3F        ; looks for the cartridge signature, Z = 1 if found

; KERNAL, tape routines that are kept
READST    = $90          ; status: $10 = VERIFY error
VERIFY    = $93          ; 0 = LOAD, 1 = VERIFY
TPTR      = $AC          ; address of the next byte of the block (2 bytes)
STOPKEY   = $FFE1        ; Z = 1 if STOP is pressed. Y is kept
SETBUF    = $F854        ; block = tape buffer: start in $C1/$C2, end in $AE/$AF
SETPTR    = $FBD2        ; TPTR = $C1/$C2
CMPPTR    = $FD11        ; C = 1 if TPTR has reached the end, $AE/$AF
INCPTR    = $FD1B        ; TPTR + 1

; Zero page of the cartridge loader, set back to 0 before the cartridge is started
PTR       = $C1          ; address of the next byte (2 bytes)
LEN       = $C3          ; bytes left in the block (2 bytes)

BLUE      = 6
CYAN      = 3
RED       = 2

;------------------------------------------------------------------------------
; Reset of the KERNAL ($FD22): the call of CARTTEST goes through BOOT.
; The stack is ready, the interrupts are disabled and the decimal mode is off.
;------------------------------------------------------------------------------
          * = $FD27
          JSR BOOT

;------------------------------------------------------------------------------
; Changes in the tape routines, for LOAD, VERIFY and SAVE
;------------------------------------------------------------------------------
          * = $F86C            ; search of a program: any name is accepted
          CLC
          RTS

          * = $F894            ; no "PRESS PLAY ON TAPE"
          CLC
          RTS

          * = $F8B7            ; no "PRESS RECORD & PLAY ON TAPE"
          CLC
          RTS

          * = $F8C6            ; reads a header
          JMP RDHEAD
          JMP RDBLOCK          ; $F8C9: reads a block from $C1/$C2 to $AE/$AF

          * = $F8EA            ; writes a block from $C1/$C2 to $AE/$AF
          JMP WRBLOCK

;------------------------------------------------------------------------------
; The routines take the place of the tape routines
;------------------------------------------------------------------------------
          * = $F95D

;------------------------------------------------------------------------------
; GETBYTE : asks the PC for one byte
;   Output : A = byte, V = 1 if there is a STOP bit error. X and Y are kept
;------------------------------------------------------------------------------
GETBYTE:  LDA #$AA
          STA UART_TX
GETWAIT:  BIT UART_STAT        ; N = character received, V = error
          BPL GETWAIT
          LDA UART_RX          ; V does not change
          RTS

;------------------------------------------------------------------------------
; BOOT : tests F1 (column PB4, row PA7) and F3 (PB5, PA7) during 0.3 s
;   Output : the one of CARTTEST
;------------------------------------------------------------------------------
BOOT:     LDA #$7F             ; no interrupt from the VIAs, in case of SYS 64802
          STA VIA1_IER
          STA VIA2_IER
          LDX #$00
          STX VIA2_DDRA        ; rows = inputs
          DEX
          STX VIA2_DDRB        ; columns = outputs
          LDY #41              ; 41 x 256 x 29 cycles = 0.3 s
BOOTKEY:  LDA #$EF
          STA VIA2_PB          ; only the column of F1
          BIT VIA2_PA          ; N = 0 if F1 is pressed
          BPL LOADER
          LDA #$DF
          STA VIA2_PB          ; only the column of F3
          BIT VIA2_PA          ; N = 0 if F3 is pressed
          BPL BOOTF3
          DEX
          BNE BOOTKEY
          DEY
          BNE BOOTKEY
          BEQ BOOTEND          ; always

; F3: the expansion RAM is hidden until the next hardware reset. The KERNAL looks
; for the RAM after this routine
BOOTF3:   LDA #$02
          STA UART_CMD

; Goes on with the reset, the VIA being as after a hardware reset
BOOTEND:  LDA #$00
          STA VIA2_PB
          STA VIA2_DDRB
          JMP CARTTEST

;------------------------------------------------------------------------------
; LOADER : receives the blocks, then goes on with the reset
;------------------------------------------------------------------------------
LOADER:   LDX #$0F             ; VIC: no sound, only the border is displayed
          LDA #$00
LDVIC:    STA VIC,X
          DEX
          BPL LDVIC
          LDA #BLUE
          STA BORDER

          LDA #$01             ; the CPU can write in $A000-$BFFF
          STA UART_CMD

          LDY #$00             ; $A000-$BFFF = $FF: nothing is left of the
          STY PTR              ; previous cartridge
          LDX #$A0
          LDA #$FF
LDPAGE:   STX PTR+1
LDFILL:   STA (PTR),Y
          INY
          BNE LDFILL
          INX
          CPX #$C0
          BNE LDPAGE

          LDA UART_RX          ; forgets what was received before

; New block. Y = 0
LDBLOCK:  JSR LDGET            ; length
          STA LEN
          JSR LDGET
          STA LEN+1
          ORA LEN
          BEQ LDEND            ; 0 = no more block
          JSR LDGET            ; address
          STA PTR
          JSR LDGET
          STA PTR+1

LDDATA:   JSR LDGET
          STA (PTR),Y
          INC PTR
          BNE LDCOUNT
          INC PTR+1
          LDA BORDER           ; blue <-> cyan every 256 bytes
          EOR #5               ; 6 <-> 3
          STA BORDER
LDCOUNT:  LDA LEN
          BNE LDLOW
          DEC LEN+1
LDLOW:    DEC LEN
          LDA LEN
          ORA LEN+1
          BNE LDDATA
          BEQ LDBLOCK

; End: the cartridge is protected, as a real one
LDEND:    STA UART_CMD         ; A = 0
          STA BORDER
          STA PTR
          STA PTR+1
          BEQ BOOTEND          ; always

; One byte, stops everything if there is an error
LDGET:    JSR GETBYTE
          BVS LDERROR
          RTS

; Error: no signature, so that the next reset does not start a bad cartridge
LDERROR:  LDA #$FF
          STA $A004
          LDA #$00
          STA UART_CMD
          LDA #RED
          STA BORDER
LDSTOP:   JMP LDSTOP

;------------------------------------------------------------------------------
; RDHEAD : reads a header in the tape buffer
; RDBLOCK: reads the block $C1/$C2 to $AE/$AF, or compares it for VERIFY
;   Output : C = 0 if the block is complete
;            C = 1 and A = 0 if STOP is pressed, or after a STOP bit error:
;            the KERNAL displays BREAK
;------------------------------------------------------------------------------
RDHEAD:   JSR SETBUF
          JSR SETPTR
          LDY #$00
          BIT UART_STAT        ; first byte already here: no $AA
          BMI RDFIRST
RDASK:    LDA #$AA
          STA UART_TX
RDFIRST:  JSR WAITBYTE
          BCS RDEND
          TAX                  ; the type is 1 to 5: any other byte is not the
          BEQ RDASK            ; start of a header and is ignored
          CMP #6
          BCS RDASK
          BCC RDSTORE          ; always

RDBLOCK:  JSR SETPTR
          LDY #$00
RDNEXT:   JSR CMPPTR
          BCS RDDONE
          LDA #$AA
          STA UART_TX
          JSR WAITBYTE
          BCS RDEND
          LDX VERIFY
          BEQ RDSTORE
          CMP (TPTR),Y
          BEQ RDINC
          LDA #$10             ; VERIFY: different
          STA READST
          BNE RDINC            ; always
RDSTORE:  STA (TPTR),Y
RDINC:    JSR INCPTR
          JMP RDNEXT
RDDONE:   CLC
RDEND:    LDA #$00             ; C does not change
          RTS

;------------------------------------------------------------------------------
; WAITBYTE : waits for the byte of the PC, or for STOP
;   Output : C = 0, A = byte. C = 1: STOP pressed or STOP bit error. Y is kept
;------------------------------------------------------------------------------
WAITBYTE: JSR STOPKEY
          BEQ WAITSTOP
          BIT UART_STAT        ; N = character received, V = error
          BPL WAITBYTE
          LDA UART_RX          ; V does not change
          BVS WAITSTOP
          CLC
          RTS

; A byte can still arrive, because its $AA is sent: waits 0.3 s and forgets it
WAITSTOP: LDX #$00
          LDY #$00
WAITLAST: DEY
          BNE WAITLAST
          DEX
          BNE WAITLAST
          LDA UART_RX
          SEC
          RTS

;------------------------------------------------------------------------------
; WRBLOCK : sends the block $C1/$C2 to $AE/$AF, a header or the data of SAVE
;   Output : C = 0 if the block is sent. C = 1 and A = 0 if STOP is pressed
;------------------------------------------------------------------------------
WRBLOCK:  JSR SETPTR
          LDY #$00
WRNEXT:   JSR CMPPTR
          BCS WRDONE
          JSR STOPKEY
          BEQ WRSTOP
WRWAIT:   LDA UART_STAT
          AND #$20             ; the previous character is gone
          BEQ WRWAIT
          LDA (TPTR),Y
          STA UART_TX
          JSR INCPTR
          JMP WRNEXT
WRDONE:   LDA #$00
          CLC
          RTS
WRSTOP:   LDA #$00
          SEC
          RTS
