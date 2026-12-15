;============================================================================
; CAMELOT WARRIORS PC128 - BANCO 5 ($6000..$9FFF): set di caratteri (grafica delle stanze)
; Da caricare nel banco 5 (registro $A7E5 = 5). Letto da draw_room.
; Compilazione:  lwasm --decb --6809 -o camelot_banco5.bin camelot_banco5.asm
; ============================================================================
        ORG $6000
        INCLUDE "dati_charset.inc"
        END
