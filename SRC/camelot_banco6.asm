; ============================================================================
; CAMELOT WARRIORS PC128 - BANCO 6 ($6000..$9FFF): musica e testi
; Da caricare nel banco 6 (registro $A7E5 = 6). Il programma principale
; (camelot_v11.asm) lo seleziona solo per leggere questi dati, poi torna al banco 7.
; Compilazione:  lwasm --decb --6809 -o camelot_banco6.bin camelot_banco6.asm
; ============================================================================
        ORG $6000
        INCLUDE "musica3a.inc"          ; tab_div, tab_dur, mus_v0, jing_win, jing_over
        ORG $6400
        INCLUDE "musica3b.inc"          ; mus_v1
        ORG $6600
        INCLUDE "musica3c.inc"          ; mus_v2
        ORG $6800
msg_dati:                       ; riga, colonna, testo; $FE = altra riga, $FF = fine messaggio
        FCB 12,9
        FCC "THE FIRE DOESN"
        FCB $AB
        FCC "T BURN"
        FCB $FF
        FCB 12,10
        FCC "THE MIRROR OF WISDOM"
        FCB $FF
        FCB 12,11
        FCC "THE ELIXIR OF LIFE"
        FCB $FF
        FCB 12,11
        FCC "OTHER WORLD VOICE"
        FCB $FF
        FCB 12,15
        FCC "ONE LIVE"
        FCB $FF
        FCB 12,15
        FCC "TWO LIVES"
        FCB $FF
        FCB 12,14
        FCC "THREE LIVES"
        FCB $FF
        FCB 12,13
        FCC "FOUR LIVES"
        FCB $FF
        FCB 19,6
        FCC "FEAR NOT JOHNNY IT WAS ONLY"
        FCB $FE,21,6,32,32,32
        FCC "A HORRIBLE NIGHTMARE"
        FCB $FF
        ORG $8000
        INCLUDE "telefono.inc"          ; tab_divT, tel_v0..2 (melodia del telefono, stanza 28)
        END
