; ============================================================================
; CAMELOT WARRIORS v8c (6809) - scale, schermata iniziale, PSG, god mode
; Base: v4 ottimizzata (Direct Page $2F, percorsi veloci di disegno) - PC 128 Olivetti Prodest / Thomson MO6
; Rispetto alla v4 originale:
;   - Direct Page ($2F00-$2FFF) per tutte le variabili scalari (SETDP $2F)
;   - Buffer di composizione interlacciato per riga (forme +10 colori: offset 5-bit)
;   - Disegno sprite srotolato in registri senza rimbalzi RAM/chiamate (allineato / shift, dritto / specchiato)
;   - Copia rettangolo a video srotolata con LDD/STD via jump table (rcw 1..10)
;   - Sfondo (fondo / draw_room) senza MUL per cella e salto rapido tile 0
;   - Collisioni pixel-perfect (urti / urto_parti) con skip spada e righe vuote
;   - Scorrimento e sonde collisione ottimizzati
;
; Compilazione (nella cartella con i file .inc generati da estrai.py):
;   lwasm --decb --6809 -o camelot_v8c.bin camelot_v8c.asm
;
; Comandi: joystick 0 oppure A/D/frecce = cammina, W/SPAZIO/su = salta,
;          fuoco/F/Z/INVIO = spada (tenere = guardia, rilasciare = colpo)
;          + e - = piu' veloce / piu' lento
;          N = stanza successiva (prova), O = tutti gli oggetti (prova)
;          R = ricomincia, G = god mode (anche nella schermata iniziale)
; ============================================================================

STACK_TOP   EQU $31FF
PIA_SYS     EQU $A7C0       ; bit0: 1 = forme, 0 = colore
PIA_JOY     EQU $A7CC       ; direzioni joystick 0, attive basse
PIA_JOYB    EQU $A7CD       ; bit6 = fuoco, attivo basso
PIA_CRA     EQU $A7CE
PIA_CRB     EQU $A7CF
VID_MODE    EQU $A7DC
; ---- opzioni di compilazione
SND_IRQ     EQU 0           ; 1 = snd_tick chiamato da un handler IRQ a 50 Hz (vettore a $2061); non combinare con SND_DAC=1
IRQ_VEC     EQU $2061       ; indirizzo dell'handler utente (2 byte); l'handler chiude con RTI
IRQ_FLG     EQU $A7C3       ; PIA di sistema, registro di controllo B: bit 7 = flag IRQ del quadro a 50 Hz [DA VERIFICARE]
IRQ_ACK     EQU $A7C1       ; la lettura del registro dati B azzera il flag [DA VERIFICARE]
SND_DAC     EQU 1           ; 0 = PSG SN76489 ($A7FF): musica ed effetti; 1 = solo effetti brevi sul DAC a 6 bit ($A7CD), senza musica
DAC         EQU $A7CD       ; porta B del PIA musica/joystick: bit 0-5 = DAC (DDR gia' configurato all'avvio) [DA VERIFICARE]
SFX_ATTERRA EQU 8           ; solo DAC: atterraggio dopo un salto o una caduta

PSGA        MACRO
        IFEQ SND_DAC
        STA PSG
        ENDC
        ENDM
PSGB        MACRO
        IFEQ SND_DAC
        STB PSG
        ENDC
        ENDM

PSG         EQU $A7FF       ; SN76489, porta singola [DA VERIFICARE: clock 3,579545 MHz]

ATTESA_0    EQU 1500        ; pausa iniziale (si regola con + e -)
PASSO_ATT   EQU 300
KEY_HOLD    EQU 6           ; tick per cui un tasto resta "premuto"
SPR_COL     EQU $60         ; cavaliere ciano (C64 colore 3)
T_SBUFFO    EQU 21          ; tipo del nemico colpito
VITE        EQU 5
BF_W        EQU 10          ; rettangolo di composizione: byte forme per riga
BF_H        EQU 80
BF_C_OFF    EQU BF_W        ; colori a +10 byte sulla stessa riga (offset 5-bit)
BF_STR      EQU BF_W*2      ; passo riga interlacciata (20 byte/riga, totale 1600)

; campi di un'entita'
E_TYPE      EQU 0
E_FLG       EQU 1           ; 0 = spenta, 1 = attiva, 2 = nascosta
E_COL       EQU 2
E_X         EQU 3
E_Y         EQU 5
E_SCR       EQU 7
E_PTR       EQU 9
E_FRM       EQU 11
E_CNT       EQU 12
E_N         EQU 13
E_VX        EQU 14
E_VY        EQU 15
E_WAIT      EQU 16
E_NX        EQU 17          ; da disegnare
E_NY        EQU 19
E_NF        EQU 21
E_OX        EQU 23          ; a video
E_OY        EQU 25
E_OF        EQU 27
E_SIZE      EQU 29

screen_buf  EQU $2400       ; 1000 byte ($2400..$27E7)
bf_f        EQU $2800       ; 1600 byte interlacciati ($2800..$2E3F)
DP_PAGE     EQU $2F         ; Direct Page dedicata ($2F00..$2FFF, stack $3000..$31FF)
DP_BASE     EQU $2F00

MAX_ENT     EQU 8           ; giocatore + 7 posti nemico (titolo: uccelli e striscioni)

; aree di lavoro fuori dal programma, tra bf_f ($2CFF) e la Direct Page [DA VERIFICARE: libere]
snap        EQU $27E8       ; 19 byte, nei 24 byte liberi dopo screen_buf
ents        EQU $3000       ; 8*29 = 232 byte, fine $30E8 (la pila usa la parte alta di $3100..$31FF)
ents_fine   EQU ents+E_SIZE*MAX_ENT

SFX_SALTO   EQU 0
SFX_SPADA   EQU 1
SFX_COLPO   EQU 2
SFX_OGG     EQU 3
SFX_MORTE   EQU 4
SFX_GODON   EQU 5
SFX_GODOFF  EQU 6
SFX_START   EQU 7

IN_UP       EQU $01
IN_LEFT     EQU $04
IN_RIGHT    EQU $08
IN_FIRE     EQU $10

; bit di flg (stessi del gioco originale, entita' +$0D)
F_SALTO     EQU $08
F_SIN       EQU $10
F_DES       EQU $20
F_TESTA     EQU $40
F_TERRA     EQU $80

; ============================================================================
; VARIABILI IN DIRECT PAGE ($2F00..$2FFF)
; ============================================================================
            SETDP DP_PAGE

room        EQU DP_BASE+0
vite        EQU DP_BASE+1
; --- stato del cavaliere (copiato all'ingresso di ogni stanza)
px          EQU DP_BASE+2   ; 8.8 in caratteri: 32 unita' = 1 pixel
py          EQU DP_BASE+4
cx          EQU DP_BASE+6   ; posizione candidata
cy          EQU DP_BASE+8
vx          EQU DP_BASE+10
vy          EQU DP_BASE+11
flg         EQU DP_BASE+12
pflg        EQU DP_BASE+13  ; flg del tick precedente
frm         EQU DP_BASE+14
cnt         EQU DP_BASE+15
jc          EQU DP_BASE+16  ; $FF = stacco, 1..14 = salita
sink        EQU DP_BASE+17
lastc       EQU DP_BASE+18
atk         EQU DP_BASE+19
ptype       EQU DP_BASE+20  ; 0 cavaliere, 1 rana, 21 sbuffo
px_fine     EQU DP_BASE+21

inp         EQU DP_BASE+21
keybits     EQU DP_BASE+22
keytmr      EQU DP_BASE+23
morto       EQU DP_BASE+24
inv         EQU DP_BASE+25
suolo       EQU DP_BASE+26
tr_fase     EQU DP_BASE+27
tr_to       EQU DP_BASE+28
tr_next     EQU DP_BASE+29
tr_snap     EQU DP_BASE+30
tr_dest     EQU DP_BASE+31
tf_old      EQU DP_BASE+32
sparato     EQU DP_BASE+33
forza       EQU DP_BASE+34
og_h        EQU DP_BASE+35
og_w        EQU DP_BASE+36
cel_r       EQU DP_BASE+37
cel_c       EQU DP_BASE+38
sc_on       EQU DP_BASE+39
sc_pos      EQU DP_BASE+40
sc_half     EQU DP_BASE+41
sc_dir      EQU DP_BASE+42
kc0         EQU DP_BASE+43
kc1         EQU DP_BASE+44
kr0         EQU DP_BASE+45
kr1         EQU DP_BASE+46
attesa      EQU DP_BASE+47
spell_ent   EQU DP_BASE+49
sc_ptr      EQU DP_BASE+51
sc_base     EQU DP_BASE+53
fbase       EQU DP_BASE+55
co_fine     EQU DP_BASE+57
fa_base     EQU DP_BASE+59
joy_ok      EQU DP_BASE+61
immune      EQU DP_BASE+62
lamp        EQU DP_BASE+63
nb_su       EQU DP_BASE+64
nb_dx       EQU DP_BASE+65
nb_giu      EQU DP_BASE+66
nb_sx       EQU DP_BASE+67
thr         EQU DP_BASE+68
blk         EQU DP_BASE+69
an_dly      EQU DP_BASE+70
an_first    EQU DP_BASE+71
an_last     EQU DP_BASE+72
nblk        EQU DP_BASE+73
bw          EQU DP_BASE+74
bh          EQU DP_BASE+75
r_cnt       EQU DP_BASE+76
c_cnt       EQU DP_BASE+77
tbase       EQU DP_BASE+78
cur_chs     EQU DP_BASE+80
cur_col     EQU DP_BASE+82
cur_col_128 EQU DP_BASE+84
col0        EQU DP_BASE+86
sys_dp      EQU DP_BASE+87
t_cnt       EQU DP_BASE+88
u_cnt       EQU DP_BASE+89
en_dly      EQU DP_BASE+90
en_first    EQU DP_BASE+91
en_last     EQU DP_BASE+92
en_old      EQU DP_BASE+93
urto_sp     EQU DP_BASE+94
kp_n        EQU DP_BASE+95
ep_n        EQU DP_BASE+96
ka_fl       EQU DP_BASE+97
kb_fl       EQU DP_BASE+98
ra          EQU DP_BASE+99
rb          EQU DP_BASE+100
d_col       EQU DP_BASE+101
k_cnt       EQU DP_BASE+102
mulv        EQU DP_BASE+103
n_rett      EQU DP_BASE+104
rc0         EQU DP_BASE+105
rcw         EQU DP_BASE+106
ry0         EQU DP_BASE+107
rh          EQU DP_BASE+108
i_col       EQU DP_BASE+109
fy          EQU DP_BASE+110
fn          EQU DP_BASE+111
f_col       EQU DP_BASE+112
l_cnt       EQU DP_BASE+113
p_col       EQU DP_BASE+114
p_n         EQU DP_BASE+115
p_fl        EQU DP_BASE+116
relx        EQU DP_BASE+117
rely        EQU DP_BASE+118
r0          EQU DP_BASE+119
colb        EQU DP_BASE+120
k0          EQU DP_BASE+121
kn          EQU DP_BASE+122
pia_col     EQU DP_BASE+123
pia_for     EQU DP_BASE+124
c1          EQU DP_BASE+125
c2          EQU DP_BASE+126
ur_ent      EQU DP_BASE+127
ka_x        EQU DP_BASE+129
ka_y        EQU DP_BASE+131
ka_g        EQU DP_BASE+133
kb_g        EQU DP_BASE+135
d_x         EQU DP_BASE+137
d_y         EQU DP_BASE+139
sa          EQU DP_BASE+141
sb          EQU DP_BASE+143
ag_ent      EQU DP_BASE+145
rn_ent      EQU DP_BASE+147
ux0         EQU DP_BASE+149
ux1         EQU DP_BASE+151
uy0         EQU DP_BASE+153
uy1         EQU DP_BASE+155
bpx         EQU DP_BASE+157
bpy         EQU DP_BASE+159
tmp         EQU DP_BASE+161
src         EQU DP_BASE+163
dst         EQU DP_BASE+165
sb_col      EQU DP_BASE+167
sb_ptr      EQU DP_BASE+169
cp_c_fn     EQU DP_BASE+171
cp_f_fn     EQU DP_BASE+173
b0          EQU DP_BASE+175 ; 3 byte
lm          EQU DP_BASE+178 ; 4 byte
lf          EQU DP_BASE+182 ; 4 byte (adiacente a lm: lf = lm + 4)
lsav        EQU DP_BASE+186 ; 3 byte
rc0_x8      EQU DP_BASE+189 ; 2 byte
; --- suono e schermata iniziale
mus_on      EQU DP_BASE+192
mus_loop    EQU DP_BASE+193
pch         EQU DP_BASE+194 ; byte di canale PSG ($80,$A0,$C0,$E0)
tt          EQU DP_BASE+195
tcol        EQU DP_BASE+196
tcn         EQU DP_BASE+197
god         EQU DP_BASE+198 ; 1 = god mode
god_ch      EQU DP_BASE+199 ; scritta da ridisegnare
sf_dur      EQU DP_BASE+200
sf_tot      EQU DP_BASE+201
sf_step     EQU DP_BASE+202
sf_noi      EQU DP_BASE+203 ; $D0 = tono, $F0 = rumore
sf_div      EQU DP_BASE+204 ; 2 byte
sw_n        EQU DP_BASE+206 ; 2 byte
; tre voci musicali da 12 byte: ptr(2) cnt ch ini(2) att gate ecnt retp(2) retn
v0          EQU DP_BASE+208
v1          EQU DP_BASE+220
v2          EQU DP_BASE+232
st_on       EQU DP_BASE+244 ; scale: zona attiva (bit 1 del flag originale)
st_a        EQU DP_BASE+245 ; scale: nella zona (niente salto)
st_b        EQU DP_BASE+246 ; scale: sulla scala
st_arm      EQU DP_BASE+247 ; scale: inversione armata
sf_sh       EQU DP_BASE+248 ; effetti: scorrimento del decadimento del volume
ts_mov      EQU DP_BASE+249 ; titolo: rettangoli ridisegnati nell'ultimo passo
ts_ok       EQU DP_BASE+250 ; titolo: il fuoco e' stato rilasciato
TICK_DLY    EQU 2000        ; ritardo di un quadro musicale (~16 ms + lavoro del ciclo), piu' basso = piu' veloce
TITOLO_VEL  EQU 1           ; titolo: quadri originali (20 ms) per ogni passo disegnato
mus_tab     EQU DP_BASE+252 ; (2 byte) tabella divisori della musica in corso, meno 2
tel_on      EQU DP_BASE+254 ; 1 = suona la melodia del telefono (effetti muti, come nell originale)
dp_fine     EQU DP_BASE+251

; --- banco 6 (indirizzi dal sorgente camelot_banco6.asm)
BANCO_REG   EQU $A7E5       ; selezione banco RAM $6000..$9FFF [DA VERIFICARE: bit alti del registro]
BANCO_DEF   EQU 7
BANCO_DATI  EQU 6
BANCO_CHS   EQU 5
kb          EQU $2EC0       ; scorrimento: 4 byte (col0,col1,riga0,riga1) per entita' protetta (32 byte)
rl          EQU $2EE0       ; scorrimento: puntatori alle entita' che coprono la riga (16 byte)
rlc         EQU $2EF0
kbn         EQU $2EF1
kbp         EQU $2EF2       ; 2 byte
bank_cur   EQU $2EF4       ; banco selezionato (copia software di $A7E5; l'IRQ lo ripristina)
fx_air      EQU $2EF5       ; solo DAC: 1 = il cavaliere in aria (per il suono di atterraggio)
JOY_IRQ     EQU $2EF6       ; >0 mentre si leggono le porte del joystick: la IRQ che ne deriva va scartata
fi_lst      EQU $2E98       ; fiamma: coppie riga,colonna dei caratteri $E0/$E1 della stanza (max 8)
fi_buf      EQU $2EA8       ; fiamma: 16 byte del fotogramma
fi_cnt      EQU $2EF8
fi_fr       EQU $2EF9       ; 0 o 16: fotogramma
fi_room     EQU $2EFA
fi_n        EQU $2EFB
glb         EQU $2E40       ; 8 byte: copia del carattere corrente
vs_prev     EQU $2E48       ; titolo: ultimo stato del bit di quadro
vs_frm      EQU $2E49       ; titolo: quadri contati e non ancora consumati dall'animazione
vs_en       EQU $2E4A       ; 1 = i quadri vengono contati (e la musica avanza) durante il disegno
vs_bad      EQU $2E4B       ; 1 = il segnale di quadro non c'e': si usa il ritardo software
VSYNC_REG   EQU $A7E7       ; bit 7 = INITN (cambia ogni quadro, 50 Hz) [DA VERIFICARE]
VS_TMO      EQU 1500        ; tentativi di attesa del quadro prima di rinunciare
charset_a   EQU $6000
charset_b   EQU $6800
tab_div     EQU $6000
tab_dur     EQU $6038
mus_v0      EQU $6040
jing_win    EQU $60F6
jing_over   EQU $60FD
mus_v1      EQU $6400
mus_v2      EQU $6600
msg_dati    EQU $6800
tab_divT    EQU $8000
tel_v0      EQU $8038
tel_v1      EQU $808E
tel_v2      EQU $80D3
        ORG $3200

start:
		LDB #$30
		STB $A7DD
		LDB #$14
		SWI
		FCB $02
		LDB $2019
		ORB #$08
		STB $2019
        ORCC #$50
        LDS #STACK_TOP
        TFR DP,A
        PSHS A
        LDA #DP_PAGE
        TFR A,DP
        LDX #DP_BASE
        CLRA
st_clrdp:
        STA ,X+
        CMPX #dp_fine
        BLO st_clrdp
        PULS A
        STA sys_dp

        CLR VID_MODE
        LDA PIA_SYS
        ANDA #$E1
        STA PIA_SYS

        ; Configura direzioni/fuoco joystick come ingressi
        LDA PIA_CRA
        ANDA #$FB
        STA PIA_CRA
        CLR PIA_JOY
        ORA #$04
        STA PIA_CRA
        LDA PIA_CRB
        ANDA #$FB
        STA PIA_CRB
        LDA #$3F
        STA PIA_JOYB
        LDA PIA_CRB
        ORA #$04
        STA PIA_CRB

        IFNE SND_IRQ
        LDA #BANCO_DEF
        STA bank_cur
        CLR JOY_IRQ
        LDX #irq_snd
        STX IRQ_VEC
        ENDC
        ANDCC #$AF              ; IRQ attivi: servono alla tastiera del Monitor
        JSR snd_init
        JSR mtr_init
        JSR title_screen

new_game:
        LDS #STACK_TOP
        LDA #DP_PAGE
        TFR A,DP
        LDA #VITE
        STA vite
        LDA #1
        STA room
        LDX #px
ng_clr:
        CLR ,X+
        CMPX #px_fine
        BLO ng_clr
        CLR keybits
        CLR keytmr
        LDD #$0A00              ; colonna 10
        STD px
        STD cx
        LDD #$12A0              ; riga 18, frazione $A0
        STD py
        STD cy
        LDA #14
        STA frm
        CLR inv
        CLR tr_fase
        CLR tr_next
        CLR tr_snap
        LDD #ATTESA_0
        STD attesa

enter_room:
        JSR snd_stop
        CLR st_on
        CLR st_arm
        CLR st_a
        CLR st_b
        LBSR salva_stato         ; stato all'ingresso, per ripartire dopo la morte
        CLR immune
        CLR morto
        CLR forza
        CLR suolo
        JSR load_room
        JSR togli_raccolti
        JSR draw_room
        JSR sc_prepara
        JSR ent_load
        JSR calc_tutti
        JSR aggiorna

main_loop:
        JSR snd_tick
        JSR read_input
        JSR tick_logic          ; A <> 0 = nuova stanza
        TSTA
        BNE ml_cambia
        JSR eventi
        TSTA
        BNE ml_cambia
        JSR ent_update
        JSR calc_tutti
        TST morto
        LBNE muori
        JSR urti
        JSR aggiorna
        TST morto
        LBNE muori
        LDB n_rett              ; piu' c'e' da disegnare, meno si aspetta
        BEQ ml_p0
        CMPB #1
        BNE main_loop
        LDD attesa
        LSRA
        RORB
        LSRA
        RORB
        BRA ml_p1
ml_p0:
        LDD attesa
ml_p1:
        TFR D,X
        BEQ main_loop
ml_wait:
        LEAX -1,X
        BNE ml_wait
        BRA main_loop
ml_cambia:
        STA room
        CLR atk
        CMPA #30
        LBNE enter_room
        BRA enter_room_30

salva_stato:
        LDX #px
        LDU #snap
ss_cp:
        LDA ,X+
        STA ,U+
        CMPX #px_fine
        BLO ss_cp
        RTS

enter_room_30:                  ; finale: mostra la stanza, poi ricomincia
        JSR load_room
        JSR draw_room
        LDA #0
        LDX #jing_win
        LDY #0
        LDU #0
        JSR mus_play
        LDX #170
        JSR snd_wait
        LDA #8                  ; "fear not Johnny, it was only a horrible nightmare"
        JSR mostra_msg
        LBRA title_new

muori:                          ; il cavaliere lampeggia, poi riparte
        JSR aggiorna
        LDA #SFX_MORTE
        JSR sfx_play
        LDA #8
        STA lamp
mu_lp:
        LDX #8                  ; 8 x 16 ms (come i $4000 giri di prima)
        JSR snd_wait
        LDD ents+E_NF
        BEQ mu_on
        LDD #0
        BRA mu_set
mu_on:
        LDX #ents
        JSR calc_uno
        LDD ents+E_NF
mu_set:
        STD ents+E_NF
        JSR aggiorna
        DEC lamp
        BNE mu_lp
        TST god                 ; god mode: vite infinite
        BNE mu_god
        DEC vite
        LBEQ game_over
mu_god:
        TST god
        BNE mu_nm
        LDA vite                ; "ONE LIFE".."FOUR LIVES"
        ADDA #3
        JSR mostra_msg
mu_nm:
        CLR tr_fase
        LDX #snap
        LDU #px
mu_cp:
        LDA ,X+
        STA ,U+
        CMPU #px_fine
        BLO mu_cp
        LBRA enter_room

; ============================================================================
; INGRESSI -> inp (IN_UP, IN_LEFT, IN_RIGHT, IN_FIRE)
; ============================================================================
read_input:
        LDA sys_dp
        TFR A,DP
        FCB $3F,$0C             ; Monitor: tasto premuto?
        BCC ri_no_swi
        FCB $3F,$0A             ; Monitor: legge il carattere in B
        LDA #DP_PAGE
        TFR A,DP
        CMPB #'n'
        LBEQ ri_next
        CMPB #'='
        BEQ ri_piu
        CMPB #'+'
        BNE ri_nopiu
ri_piu:
        LDD attesa
        SUBD #PASSO_ATT
        BPL ri_att
        LDD #0
        BRA ri_att
ri_no_swi:
        LDA #DP_PAGE
        TFR A,DP
        LBRA ri_nokey
ri_nopiu:
        CMPB #'-'
        BNE ri_nomeno
        LDD attesa
        ADDD #PASSO_ATT
ri_att:
        STD attesa
        LBRA ri_nokey
ri_nomeno:
        CMPB #'g'
        BEQ ri_god
        CMPB #'G'
        BEQ ri_god
        CMPB #'r'
        LBEQ new_game
        CMPB #'R'
        LBEQ new_game
        LDA #IN_FIRE
        CMPB #'f'
        BEQ ri_set
        CMPB #'F'
        BEQ ri_set
        CMPB #'z'
        BEQ ri_set
        CMPB #'Z'
        BEQ ri_set
        CMPB #$0D
        BEQ ri_set
        LDA #IN_LEFT
        CMPB #'a'
        BEQ ri_set
        CMPB #'A'
        BEQ ri_set
        CMPB #$08
        BEQ ri_set
        LDA #IN_RIGHT
        CMPB #'d'
        BEQ ri_set
        CMPB #'D'
        BEQ ri_set
        CMPB #$09
        BEQ ri_set
        LDA #IN_UP
        CMPB #'w'
        BEQ ri_set
        CMPB #'W'
        BEQ ri_set
        CMPB #$0B
        BEQ ri_set
        CMPB #$20
        BEQ ri_set
        BRA ri_nokey
ri_set:
        STA keybits
        LDA #KEY_HOLD
        STA keytmr
        BRA ri_joy
ri_god:
        LDA god
        EORA #1
        STA god
        STA god_ch
        LDA #SFX_GODOFF
        TST god
        BEQ ri_gs
        LDA #SFX_GODON
ri_gs:
        JSR sfx_play
        LBRA ri_nokey
ri_next:
        LDA room
        INCA
        CMPA #30
        BLS ri_nx1
        LDA #1
ri_nx1:
        STA room
        LDS #STACK_TOP
        CLR tr_fase
        CLR tr_next
        LDA ptype
        CMPA #T_SBUFFO          ; non restare sbuffo
        BNE ri_nx2
        CLR ptype
ri_nx2:
        LBRA enter_room
ri_nokey:
        LDA keytmr
        BEQ ri_joy
        DEC keytmr
        BNE ri_joy
        CLR keybits
ri_joy:
        IFNE SND_IRQ
        INC JOY_IRQ
        ENDC
        LDA PIA_JOY
        COMA
        ANDA #IN_UP+IN_LEFT+IN_RIGHT
        ORA keybits
        IFNE SND_IRQ
        INC JOY_IRQ
        ENDC
        LDB PIA_JOYB
        BITB #$40
        BEQ ri_premuto
        LDB #1
        STB joy_ok              ; visto almeno una volta rilasciato
        BRA ri_nf
ri_premuto:
        TST joy_ok              ; premuto fin dall'avvio: lo ignora
        BEQ ri_nf
        ORA #IN_FIRE
ri_nf:
        STA inp
        RTS

; ============================================================================
; LOGICA DI UN TICK (traduzione del modello verificato sull'originale)
; Ritorna A = 0, oppure il numero della nuova stanza.
; ============================================================================
tick_logic:
        TST tr_fase
        BEQ tl_normale
        LBRA trasforma
tl_normale:
        TST ptype               ; la rana non affonda
        BNE tl_nowater
        LDA room                ; acqua: stanze 4, 10, 12
        CMPA #4
        BEQ tl_acqua
        CMPA #10
        BEQ tl_acqua
        CMPA #12
        BNE tl_nowater
tl_acqua:
        LDA lastc
        CMPA #$68
        BNE tl_nowater
        LDA #1
        STA sink
tl_nowater:
        TST sink
        BEQ tl_vivo
        LDD py
        ADDD #$0040
        STD cy
        CMPA #$17
        BLO tl_nuovo0
        LDA #1                  ; affogato
        STA morto
        CLRA
        RTS
tl_nuovo0:
        CLRA
        PSHS A
        BRA tl_commit

tl_vivo:
        JSR st_zona
        BSR collide
        TST atk
        BEQ tl_noatk
        JSR attacco             ; durante il fendente non ci si muove
        CLRA
        PSHS A
        BRA tl_commit
tl_noatk:
        LDA jc
        BMI tl_launch
        BNE tl_rise
        TST st_b
        BEQ tl_nsc
        TST ptype
        BNE tl_nsc
        JSR do_stairs
        BRA tl_exits
tl_nsc:
        LDA flg
        BPL tl_fall
        JSR do_ground
        BRA tl_exits
tl_launch:
        JSR do_launch
        BRA tl_exits
tl_rise:
        JSR do_rise
        BRA tl_exits
tl_fall:
        JSR do_fall
tl_exits:
        JSR scorri
        JSR fiamma
        JSR telefono
        JSR do_exits            ; A = nuova stanza o 0
        PSHS A
tl_commit:
        LDD cx
        STD px
        LDD cy
        STD py
        LDA flg
        STA pflg
        PULS A,PC

; ---------------------------------------------------------------------------
; Contatti con lo sfondo (X resta puntato a #screen_buf in tutto il ciclo)
collide:
        LDA flg
        ANDA #$0F
        STA flg
        LDA #$80                ; soglia di solidita' stanze 1-18
        LDB room
        CMPB #19
        BLO co_th
        LDA #$A4                ; castello
co_th:
        STA thr
        LDA cy                  ; riga
        LDB #40
        MUL
        ADDB cx                 ; + colonna
        ADCA #0
        STD fbase               ; base dei piedi
        STD tbase
        LDY #sonde
        LDX #sonde_fine
        STX co_fine
        TST ptype
        BEQ co_prep
        LDA cy                  ; rana: lati e testa 2 righe piu' in basso
        ADDA #2
        LDB #40
        MUL
        ADDB cx
        ADCA #0
        STD tbase
        LDY #sonde_rana
        LDX #sonde_rana_fine
        STX co_fine
co_prep:
        LDX #screen_buf
co_lp:
        LDD tbase
        ADDD ,Y++
        CMPD #1000
        BHS co_nx               ; fuori schermo (anche riga negativa)
        LDA D,X
        CMPA thr
        BLO co_nx
        LDA ,Y
        ORA flg
        STA flg
co_nx:
        LEAY 1,Y
        CMPY co_fine
        BLO co_lp
        TST vy                  ; in salita non si cerca il terreno
        BMI co_rts
        LDD #241                ; riga +6, colonna +1
        BSR co_piede
        TST ptype
        BEQ co_p2
        LDD #242
        BSR co_piede
        LDD #243                ; rana: colonne 1-3
        BRA co_piede
co_p2:
        LDD #242                ; riga +6, colonna +2
co_piede:
        ADDD fbase
        CMPD #1000
        BHS co_rts
        LDA D,X
        STA lastc
        CMPA thr
        BHS co_terra
        CMPA #$67               ; pedana speciale
        BNE co_rts
co_terra:
        STA suolo               ; codice sotto i piedi (pedane degli eventi)
        LDA flg
        ORA #F_TERRA
        STA flg
co_rts:
        RTS

sonde:
        FDB 0
        FCB F_SIN
        FDB 40
        FCB F_SIN
        FDB 80
        FCB F_SIN
        FDB 120
        FCB F_SIN
        FDB 160
        FCB F_SIN
        FDB 200
        FCB F_SIN
        FDB 3
        FCB F_DES
        FDB 43
        FCB F_DES
        FDB 83
        FCB F_DES
        FDB 123
        FCB F_DES
        FDB 163
        FCB F_DES
        FDB 203
        FCB F_DES
        FDB 1
        FCB F_TESTA
sonde_fine:
sonde_rana:
        FDB 0
        FCB F_SIN
        FDB 40
        FCB F_SIN
        FDB 80
        FCB F_SIN
        FDB 120
        FCB F_SIN
        FDB 2
        FCB F_DES
        FDB 42
        FCB F_DES
        FDB 82
        FCB F_DES
        FDB 122
        FCB F_DES
        FDB 1
        FCB F_TESTA
sonde_rana_fine:

; ---------------------------------------------------------------------------
; Animazione. Ingressi an_dly, an_first, an_last. C=1 se il fotogramma avanza.
anim:
        LDA frm
        CMPA an_first
        BLO an_reset
        CMPA an_last
        BHI an_reset
        LDA cnt
        CMPA an_dly
        BHS an_adv
        INCA
        STA cnt
        ANDCC #$FE
        RTS
an_reset:
        LDA an_first
        STA frm
        CLR cnt
        ANDCC #$FE
        RTS
an_adv:
        CLR cnt
        LDA frm
        CMPA an_last
        BLO an_inc
        LDA an_first
        BRA an_st
an_inc:
        INCA
an_st:
        STA frm
        ORCC #$01
        RTS

; X = voce di mosse (ritardo, primo, ultimo, vy, vx)
anim_x:
        LDA ,X
        STA an_dly
        LDA 1,X
        STA an_first
        LDA 2,X
        STA an_last
        BRA anim

apply_v:                        ; candidata = posizione + velocita'
        LDB vx
        SEX
        ADDD px
        STD cx
        LDB vy
        SEX
        ADDD py
        STD cy
        RTS

walls_apply:                    ; contro un muro vx diventa -1 / +1
        LDA vx
        BPL wa_des
        LDA flg
        BITA #F_SIN
        BEQ apply_v
        LDA #$FF
        STA vx
        BRA apply_v
wa_des:
        LDA flg
        BITA #F_DES
        BEQ apply_v
        LDA #1
        STA vx
        BRA apply_v

; ---------------------------------------------------------------------------
do_launch:                      ; stacco: anima, non si muove
        LDX #mosse+$10
        LDA vx
        BPL la_dx
        LDX #mosse+$15
la_dx:
        TST ptype
        BEQ la_cav
        LEAX $26,X
la_cav:
        LDA #$FF
        STA jc
        LDA 4,X
        STA vx
        LDA 3,X
        STA vy
        BSR anim_x
        BCC la_rts
        LDA #14                 ; 14 tick di salita
        STA jc
        LDA #SFX_SALTO
        JSR sfx_play
        LDA flg
        ORA #F_SALTO
        STA flg
la_rts:
        RTS

do_rise:
        IFNE SND_DAC
        LDA #1
        STA fx_air
        ENDC
        DEC jc
        LDA flg
        ANDA #$7F
        STA flg
        LDA mosse+$13
        STA vy
        LDX #mosse+$10
        LDA vx
        BPL rs_dx
        LDX #mosse+$15
rs_dx:
        LDA 4,X
        STA vx
        LDA flg
        BITA #F_TESTA
        BEQ walls_apply
        TST vx
        BMI rs_sin
        BITA #F_DES
        BNE rs_stop
        LBRA walls_apply
rs_sin:
        BITA #F_SIN
        LBEQ walls_apply
rs_stop:
        RTS

do_fall:
        IFNE SND_DAC
        LDA #1
        STA fx_air
        ENDC
        LDA flg
        BITA #F_SALTO
        BNE fa_1                ; caduta dal salto: vx invariata
        LDA #1                  ; caduta da un bordo: quasi verticale
        TST vx
        BPL fa_0
        LDA #$FF
fa_0:
        STA vx
fa_1:
        LDX #mosse
        TST ptype
        BEQ fa_cav
        LEAX $26,X
fa_cav:
        STX fa_base
        LDB 1,X                 ; fotogramma di caduta a destra
        TST vx
        BPL fa_2
        LDA flg
        BITA #F_SIN
        BEQ fa_1s
        LDA #$FF
        STA vx
fa_1s:
        LDX fa_base
        LDB 3,X                 ; fotogramma di caduta a sinistra
fa_2:
        STB an_first
        STB an_last
        LDX fa_base
        LDA ,X
        STA an_dly
        LDA 2,X
        STA vy
        LBSR anim
        LBCS walls_apply
        RTS

do_ground:
        IFNE SND_DAC
        TST fx_air
        BEQ gr_nf
        CLR fx_air
        LDA #SFX_ATTERRA
        JSR sfx_play
gr_nf:
        ENDC
        LDA pflg
        BMI gr_in               ; era gia' a terra
        LDA #1                  ; appena atterrato: posa ferma e allineamento
        TST ptype
        BEQ gr_cav
        CLRA                    ; rana: 0 a sinistra, 3 a destra
        TST vx
        BMI gr_f
        LDA #3
        BRA gr_f
gr_cav:
        TST vx
        BMI gr_f
        LDA #15
gr_f:
        STA frm
        LDA flg
        ANDA #$F7
        STA flg
        LDA #$C0
        STA cy+1
gr_in:
        LDA inp
        TST st_a                ; nella zona scale non si salta
        BNE gr_nj
        BITA #IN_UP
        LBNE do_launch
gr_nj:
        BITA #IN_LEFT
        BEQ gr_r
        LDX #mosse+$0B
        TST ptype
        BEQ gr_sx
        LDX #mosse+$31
gr_sx:
        LDB #F_SIN
        BSR do_walk
gr_r:
        LDA inp
        BITA #IN_RIGHT
        BEQ gr_fuoco
        LDX #mosse+$06
        TST ptype
        BEQ gr_dx
        LDX #mosse+$2C
gr_dx:
        LDB #F_DES
        BSR do_walk
gr_fuoco:
        TST ptype               ; la rana non ha la spada
        BNE gr_rts
        LDA inp
        BITA #IN_FIRE
        BEQ gr_rts
        LDA #1
        STA atk
        BRA attacco
gr_rts:
        RTS

; ---------------------------------------------------------------------------
; Fendente: 1 = sguaina, 2 = guardia (finche' si tiene il fuoco), 3 = colpo
attacco:
        LDA atk
        CMPA #2
        BHI at_colpo
        BEQ at_guardia
        LDX #mosse+$1A          ; sguaina a destra
        TST vx
        BPL at_1
        LDX #mosse+$20
at_1:
        JSR anim_x
        BCC at_rts
        LDA #2
        STA atk
at_rts:
        RTS
at_guardia:
        LDA inp
        BITA #IN_FIRE
        BNE at_rts
        LDA #3
        STA atk
        LDA #SFX_SPADA
        JSR sfx_play
at_colpo:
        LDX #mosse+$1D
        TST vx
        BPL at_2
        LDX #mosse+$23
at_2:
        JSR anim_x
        BCC at_rts
        LDA #1                  ; posa ferma
        TST vx
        BMI at_3
        LDA #15
at_3:
        STA frm
        CLR atk
        RTS

; X = voce di mosse, B = bit del muro che blocca
do_walk:
        STB blk
        LDA 3,X
        STA vy
        LDA 4,X
        STA vx
        JSR anim_x
        TFR CC,B
        LDA flg
        ANDA blk
        BEQ wk_libero
        LDA 1,X
        STA frm
        RTS
wk_libero:
        BITB #$01               ; C salvato: si muove solo se ha avanzato
        LBNE apply_v
        RTS

; ---------------------------------------------------------------------------
; Uscite. A = nuova stanza o 0. Un'uscita chiusa blocca solo il suo asse.
do_exits:
        TST vx
        BPL ex_dx
        TST cx
        BNE ex_vert
        LDA nb_sx
        BEQ ex_bx
        LDB #$25
        STB cx
        RTS
ex_dx:
        LDB cx
        CMPB #$25
        BNE ex_vert
        LDA nb_dx
        BEQ ex_bx
        CLR cx
        RTS
ex_bx:
        LDD px
        STD cx
ex_vert:
        TST vy
        BPL ex_giu
        TST cy
        BNE ex_no
        LDA nb_su
        BEQ ex_by
        LDB #$17                ; l'originale parte dalla riga 23 e solleva il
        STB cy                  ; giocatore fin sopra la riga 20
ex_su:
        LDD cy
        SUBD #$007F
        STD cy
        CMPA #$14
        BHS ex_su
        LDA nb_su
        RTS
ex_giu:
        LDB cy
        CMPB #$14
        BNE ex_no
        LDA nb_giu
        BEQ ex_by
        LDB #$FE
        STB cy
        RTS
ex_by:
        LDD py
        STD cy
ex_no:
        CLRA
        RTS

; ============================================================================
; STANZE
; ============================================================================
load_room:
        LDX #screen_buf
        LDD #0
lr_clr:
        STD ,X++
        CMPX #screen_buf+1000
        BLO lr_clr
        LDB room
        DECB
        ASLB
        LDX #room_tbl
        LDU B,X
        LDD ,U++
        STD nb_su               ; su, destra
        LDD ,U++
        STD nb_giu              ; giu, sinistra
        LDA ,U+
        STA nblk
        BEQ lr_fine
lr_blk:
        LDD ,U++                ; posizione = riga*40+colonna
        ADDD #screen_buf
        TFR D,X
        LDY ,U++
        LDD ,Y++
        STA bw
        STB bh
lr_riga:
        LDB bw
        PSHS X
lr_car:
        LDA ,Y+
        BEQ lr_trasp
        STA ,X
lr_trasp:
        LEAX 1,X
        DECB
        BNE lr_car
        PULS X
        LEAX 40,X
        DEC bh
        BNE lr_riga
        DEC nblk
        BNE lr_blk
lr_fine:
        RTS

draw_room:
        LDX #col_a
        LDB room
        CMPB #13
        BLO dr_set
        LDX #col_lago
        CMPB #19
        BLO dr_set
        LDX #col_b
        LDD #charset_b
        BRA dr_sto
dr_set:
        LDD #charset_a
dr_sto:
        STD cur_chs
        STX cur_col
        LDA ,X
        STA col0
        LEAX 128,X
        STX cur_col_128

        PSHS CC
        ORCC #$50
        LDA PIA_SYS             ; piano forme
        ORA #$01
        STA PIA_SYS
        LDA #BANCO_CHS          ; i caratteri sono nel banco 5 (questo codice e' sotto $6000)
        STA bank_cur
        STA BANCO_REG
        LDU #screen_buf
        LDY #$0000
        LDA #25
        STA r_cnt
df_riga:
        LDA #40
        STA c_cnt
df_car:
        LDB ,U+
        BEQ df_zero             ; salta MUL per il cielo/sfondo vuoto
        LDA #8
        MUL
        ADDD cur_chs
        TFR D,X
        LDD ,X++
        STA ,Y
        STB 40,Y
        LDD ,X++
        STA 80,Y
        STB 120,Y
        LDD ,X++
        STA 160,Y
        STB 200,Y
        LDD ,X
        STA 240,Y
        STB 280,Y
        LEAY 1,Y
        DEC c_cnt
        BNE df_car
        BRA df_nxr
df_zero:
        CLRA
        STA ,Y
        STA 40,Y
        STA 80,Y
        STA 120,Y
        STA 160,Y
        STA 200,Y
        STA 240,Y
        STA 280,Y
        LEAY 1,Y
        DEC c_cnt
        BNE df_car
df_nxr:
        LEAY 280,Y
        DEC r_cnt
        BNE df_riga
        LDA #BANCO_DEF
        STA bank_cur
        STA BANCO_REG

        LDA PIA_SYS             ; piano colore
        ANDA #$FE
        STA PIA_SYS
        LDU #screen_buf
        LDX cur_col_128
        LDY #$0000
        LDA #25
        STA r_cnt
dc_riga:
        LDA #40
        STA c_cnt
dc_car:
        LDB ,U+
        EORB #$80
        LDA B,X
        STA ,Y
        STA 40,Y
        STA 80,Y
        STA 120,Y
        STA 160,Y
        STA 200,Y
        STA 240,Y
        STA 280,Y
        LEAY 1,Y
        DEC c_cnt
        BNE dc_car
        LEAY 280,Y
        DEC r_cnt
        BNE dc_riga
        PULS CC,PC

; ============================================================================
; ENTITA': aggiornamento con gli script originali
; ============================================================================
ent_load:                       ; entita' della stanza -> ents (slot 1..)
        LDX #ents
        LDD #0
ec_clr:
        STD ,X++
        CMPX #ents_fine-1
        BLO ec_clr
        CLR ,X
        LDA #1
        STA ents+E_FLG          ; slot 0 = cavaliere
        LDA #SPR_COL
        STA ents+E_COL
        CLR sparato
        LDB room
        DECB
        ASLB
        LDX #ent_tbl
        LDU B,X
        LDA ,U+
        BEQ el_fine
        STA t_cnt
        LDX #ents+E_SIZE
el_lp:
        BSR el_una
        LEAX E_SIZE,X
        DEC t_cnt
        BNE el_lp
el_fine:
        RTS

crea_ent:                       ; U = record: primo posto libero, esce in X
        LDX #ents+E_SIZE
ce_lp:
        TST E_FLG,X
        BEQ ce_ok
        LEAX E_SIZE,X
        CMPX #ents_fine
        BLO ce_lp
        LDX #ents+E_SIZE*4
ce_ok:
        CLR E_CNT,X
        CLR E_N,X
        CLR E_VX,X
        CLR E_VY,X
        CLR E_WAIT,X

el_una:                         ; record in U -> entita' in X
        LDA ,U+
        STA E_TYPE,X
        LDA ,U+
        STA E_FRM,X
        LDA ,U+
        STA E_COL,X
        LDD ,U++
        STD E_X,X
        LDD ,U++
        STD E_Y,X
        LDD ,U++
        STD E_SCR,X
        ADDD #5                 ; salta l'intestazione
        STD E_PTR,X
        LDA #1
        STA E_FLG,X
        RTS

ent_update:                     ; tutti i nemici, un tick
        LDX #ents+E_SIZE
        LDA #MAX_ENT-1
        STA t_cnt
eu_lp:
        TST E_FLG,X
        BEQ eu_nx
        BSR ent_uno
eu_nx:
        LEAX E_SIZE,X
        DEC t_cnt
        BNE eu_lp
        RTS

ent_uno:
        LDA E_TYPE,X
        CMPA #T_PALLA
        BNE en_nopalla
        DEC E_X,X               ; la palla corre di un carattere in piu'
        BRA en_scr
en_nopalla:
        CMPA #19                ; mostro: quando apre la bocca sputa (una volta)
        BNE en_nomostro
        TST E_FRM,X
        BEQ en_scr
        TST sparato
        BNE en_scr
        INC sparato
        PSHS X
        LDU #sp_mostro
        BSR crea_ent
        PULS X
        BRA en_scr
en_nomostro:
        CMPA #T_SBUFFO
        BNE en_scr
        LDA #5                  ; durante lo sbuffo il cavaliere e' immune
        STA immune
        LDA #4
        STA en_dly
        CLR en_first
        LDA #3
        STA en_last
        LDA E_FRM,X
        STA en_old
        BSR anim_e
        BCC en_rts
        LDA en_old
        CMPA #3                 ; ultimo fotogramma concluso: sparisce
        BNE en_rts
        CLR E_FLG,X
en_rts:
        RTS
en_scr:
        LDU E_SCR,X
        LDA ,U
        STA en_dly
        LDD 1,U                 ; fotogrammi verso destra
        TST E_VX,X
        BPL en_sel
        LDD 3,U                 ; verso sinistra
en_sel:
        STA en_first
        STB en_last
        BSR anim_e
        BCS passo
        RTS

anim_e:                         ; C=1 se il fotogramma avanza
        LDA E_FRM,X
        CMPA en_first
        BLO ae_reset
        CMPA en_last
        BHI ae_reset
        LDA E_CNT,X
        CMPA en_dly
        BHS ae_adv
        INCA
        STA E_CNT,X
        ANDCC #$FE
        RTS
ae_reset:
        LDA en_first
        STA E_FRM,X
        CLR E_CNT,X
        ANDCC #$FE
        RTS
ae_adv:
        CLR E_CNT,X
        LDA E_FRM,X
        CMPA en_last
        BLO ae_inc
        LDA en_first
        BRA ae_st
ae_inc:
        INCA
ae_st:
        STA E_FRM,X
        ORCC #$01
        RTS

passo:                          ; un evento dello script
        TST E_N,X
        BEQ pa_leggi
        DEC E_N,X
        LDB E_VX,X
        SEX
        ADDD E_X,X
        STD E_X,X
        LDB E_VY,X
        SEX
        ADDD E_Y,X
        STD E_Y,X
        RTS
pa_leggi:
        LDU E_PTR,X
        LDA ,U
        BNE pa_1
        LDU E_SCR,X             ; $00: ricomincia
        LEAU 5,U
        LDA ,U
        BEQ pa_rts
pa_1:
        CMPA #$FF
        BNE pa_2
        CLR E_FLG,X             ; disattiva
        RTS
pa_2:
        CMPA #$FE
        BNE pa_3
        LDA #2                  ; nascosto in attesa
        STA E_FLG,X
        INC E_WAIT,X
        LDA E_WAIT,X
        CMPA 1,U
        BLO pa_salva
        CLR E_WAIT,X
        LDA #1
        STA E_FLG,X
        LDD 2,U
        STD E_X,X
        LDD 4,U
        STD E_Y,X
        LEAU 6,U
        BRA pa_salva
pa_3:
        CMPA #$FD
        BNE pa_4
        LDA sc_pos              ; fermo finche' lo scorrimento e' a un estremo
        BEQ pa_rts
        CMPA #39
        BEQ pa_rts
        LEAU 1,U
        BRA pa_salva
pa_4:
        STA E_N,X
        LDD 1,U
        STA E_VY,X
        STB E_VX,X
        LEAU 3,U
pa_salva:
        STU E_PTR,X
pa_rts:
        RTS

; ============================================================================
; STATO DA DISEGNARE: posizione in pixel e fotogramma di ogni entita'
; ============================================================================
calc_tutti:
        LDX #ents
        LDA ptype
        STA E_TYPE,X
        LDA #SPR_COL
        LDB ptype
        CMPB #T_RANA
        BNE ct_col
        LDA #$20                ; rana verde
ct_col:
        STA E_COL,X
        LDD px
        STD E_X,X
        LDD py
        STD E_Y,X
        LDA frm
        STA E_FRM,X
        LDA #MAX_ENT
        STA t_cnt
ct_lp:
        BSR calc_uno
        LEAX E_SIZE,X
        DEC t_cnt
        BNE ct_lp
        RTS

calc_uno:
        LDA E_FLG,X
        CMPA #1
        BEQ cu_vis
        LDD #0
        STD E_NF,X
        RTS
cu_vis:
        LDD E_X,X
        ADDD #16                ; 32 unita' = 1 pixel
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        STD E_NX,X
        LDD E_Y,X
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        ASRA
        RORB
        STD E_NY,X
        LDB E_TYPE,X
        ASLB
        LDU #tipo_tbl
        LDU B,U
        LDB E_FRM,X
        ASLB                    ; B < 128: al massimo 28 stati
        LDU B,U
        STU E_NF,X
        RTS

; ============================================================================
; COLLISIONI al pixel (cavaliere contro nemici)
; ============================================================================
urti:
        TST immune
        BEQ ur_via
        DEC immune
        RTS
ur_via:
        LDX #ents+E_SIZE
        LDA #MAX_ENT-1
        STA t_cnt
ur_lp:
        LDD E_NF,X
        BEQ ur_nx
        LDA E_TYPE,X
        CMPA #T_SBUFFO
        BEQ ur_nx
        STX ur_ent
        CLR urto_sp             ; 0 = solo il corpo
        BSR urto_ent
        BCC ur_spada
        TST god
        BNE ur_spada
        LDA #1
        STA morto
        RTS
ur_spada:
        LDU ents+E_NF
        LDA 4,U
        CMPA #2                 ; 1 o 2 parti = nessuna spada nel fotogramma
        BLS ur_nx0
        LDA #2                  ; ora la parte "spada"
        STA urto_sp
        BSR urto_ent
        BCC ur_nx0
        LDX ur_ent
        LDA E_TYPE,X
        LDU #immuni
ur_im:
        CMPA ,U+
        BEQ ur_nx0
        CMPU #immuni_fine
        BLO ur_im
        LDA #T_SBUFFO
        STA E_TYPE,X
        LDA #SFX_COLPO
        JSR sfx_play
        CLR E_FRM,X
        CLR E_CNT,X
        LDA #5
        STA immune
        LBSR calc_uno
ur_nx0:
        LDX ur_ent
ur_nx:
        LEAX E_SIZE,X
        DEC t_cnt
        BNE ur_lp
        RTS

immuni:
        FCB 6,7,15,20,21,28
immuni_fine:

; C=1 se una parte del cavaliere del genere urto_sp tocca il nemico ur_ent
urto_ent:
        LDU ents+E_NF
        LDA 4,U
        STA kp_n
        LEAU 5,U
ue_k:
        LDA 2,U
        ANDA #2
        CMPA urto_sp
        BNE ue_knx
        LDB ,U
        SEX
        ADDD ents+E_NX
        STD ka_x
        LDB 1,U
        SEX
        ADDD ents+E_NY
        STD ka_y
        LDA 2,U
        STA ka_fl
        LDD 3,U
        STD ka_g
        PSHS U
        LDX ur_ent
        LDU E_NF,X
        LDA 4,U
        STA ep_n
        LEAU 5,U
ue_e:
        LDX ur_ent
        LDB ,U
        SEX
        ADDD E_NX,X
        SUBD ka_x
        STD d_x                 ; nemico - cavaliere
        LDB 1,U
        SEX
        ADDD E_NY,X
        SUBD ka_y
        STD d_y
        LDA 2,U
        STA kb_fl
        LDD 3,U
        STD kb_g
        PSHS U
        BSR urto_parti
        PULS U
        BCS ue_si
        LEAU 5,U
        DEC ep_n
        BNE ue_e
        PULS U
ue_knx:
        LEAU 5,U
        DEC kp_n
        BNE ue_k
        ANDCC #$FE
        RTS
ue_si:
        PULS U
        ORCC #$01
        RTS

; due blocchi 24x21: A = cavaliere (ka_), B = nemico (kb_), distanza d_x, d_y
urto_parti:
        LDD d_x
        CMPD #23
        LBGT up_no
        CMPD #-23
        LBLT up_no
        LDD d_y
        CMPD #20
        LBGT up_no
        CMPD #-20
        LBLT up_no
        ; L = blocco di sinistra, R = blocco di destra spostato di |d_x|
        LDA d_y+1               ; riga di A = d_y, riga di B = 0 ...
        BPL up_a
        CLRA                    ; ... oppure riga di A = 0, riga di B = -d_y
        LDB d_y+1
        NEGB
        BRA up_r
up_a:
        CLRB
up_r:
        STA ra
        STB rb
        LDA #21
        SUBA ra
        SUBA rb
        STA r_cnt
        LDA ra
        LDB #3
        MUL
        ADDD ka_g
        STD sa
        LDA rb
        LDB #3
        MUL
        ADDD kb_g
        STD sb
        LDB d_x+1
        BPL up_pos
        NEGB
up_pos:
        TFR B,A
        ANDB #7
        LDX #mul_tab
        LDB B,X
        STB mulv
        LSRA
        LSRA
        LSRA
        STA d_col               ; 0..2
up_lp:
        LDU sa                  ; salta subito se una delle due righe e' tutta zero
        LDD ,U
        BNE up_chk_b
        LDA 2,U
        LBEQ up_adv
up_chk_b:
        LDU sb
        LDD ,U
        BNE up_do
        LDA 2,U
        BEQ up_adv
up_do:
        TST d_x
        BMI up_binv
        LDU sa                  ; L = A
        LDA ka_fl
        LBSR leggi_m_lsav
        LDU sb                  ; R = B
        LDA kb_fl
        LBSR leggi_m_lm
        BRA up_test
up_binv:
        LDU sb                  ; L = B
        LDA kb_fl
        BSR leggi_m_lsav
        LDU sa                  ; R = A
        LDA ka_fl
        BSR leggi_m_lm
up_test:
        CLR lm+3
        LDA mulv
        BEQ up_ns
        LDB lm+2
        MUL
        STA lm+2
        STB lm+3
        LDA mulv
        LDB lm+1
        MUL
        STA lm+1
        ORB lm+2
        STB lm+2
        LDA mulv
        LDB lm
        MUL
        STA lm
        ORB lm+1
        STB lm+1
up_ns:
        LDB d_col
        LDX #lsav
        ABX
        LDA #3
        SUBA d_col
        STA k_cnt
        LDU #lm
up_t:
        LDA ,X+
        ANDA ,U+
        BNE up_si
        DEC k_cnt
        BNE up_t
up_adv:
        LDD sa
        ADDD #3
        STD sa
        LDD sb
        ADDD #3
        STD sb
        DEC r_cnt
        LBNE up_lp
up_no:
        ANDCC #$FE
        RTS
up_si:
        ORCC #$01
        RTS

; U = riga sprite, A = flag (bit0 specchiato) -> b0..b2 e maschera in lsav o lm
leggi_m_lsav:
        LDY #lsav
        BRA lm_ent
leggi_m_lm:
        LDY #lm
lm_ent:
        BITA #1
        BNE lm_sp
        LDX #mtab+128
        LDB ,U
        EORB #$80
        LDA B,X
        STA ,Y
        LDB 1,U
        EORB #$80
        LDA B,X
        STA 1,Y
        LDB 2,U
        EORB #$80
        LDA B,X
        STA 2,Y
        RTS
lm_sp:
        LDX #mtab_r+128
        LDB 2,U
        EORB #$80
        LDA B,X
        STA ,Y
        LDB 1,U
        EORB #$80
        LDA B,X
        STA 1,Y
        LDB ,U
        EORB #$80
        LDA B,X
        STA 2,Y
        RTS

; ============================================================================
; LETTURA DI UNA RIGA DI SPRITE (per il caso generico clippato)
; ============================================================================
prendi:                         ; byte sorgente in b0..b2, specchiati in ordine inverso
        BITA #1
        BNE pr_sp
        LDD ,U
        STD b0
        LDA 2,U
        STA b0+2
        ANDCC #$FE
        RTS
pr_sp:
        LDA 2,U
        LDB 1,U
        STD b0
        LDA ,U
        STA b0+2
        ORCC #$01
        RTS

leggi_m:
        BSR prendi
        BCS lm_sp_g
        LDX #mtab+128
        BRA lm_go
lm_sp_g:
        LDX #mtab_r+128
lm_go:
        LDB b0
        EORB #$80
        LDA B,X
        STA lm
        LDB b0+1
        EORB #$80
        LDA B,X
        STA lm+1
        LDB b0+2
        EORB #$80
        LDA B,X
        STA lm+2
        RTS

leggi_f:                        ; dopo leggi_m: stessa riga, piano delle forme
        LDA p_fl
        BITA #1
        BNE lf_sp
        LDX #mtab+128
        BRA lf_go
lf_sp:
        LDX #mtab_r+128
lf_go:
        LDB b0
        ANDB #$AA
        EORB #$80
        LDA B,X
        STA lf
        LDB b0+1
        ANDB #$AA
        EORB #$80
        LDA B,X
        STA lf+1
        LDB b0+2
        ANDB #$AA
        EORB #$80
        LDA B,X
        STA lf+2
        CLR lf+3
        RTS

sposta:                         ; X = 4 byte (il quarto a 0): sposta a destra con MUL
        LDA mulv
        LDB 2,X
        MUL
        STA 2,X
        STB 3,X
        LDA mulv
        LDB 1,X
        MUL
        STA 1,X
        ORB 2,X
        STB 2,X
        LDA mulv
        LDB ,X
        MUL
        STA ,X
        ORB 1,X
        STB 1,X
        RTS

mul_tab:                        ; 2^(8-s), 0 = nessuno spostamento
        FCB 0,128,64,32,16,8,4,2

; ============================================================================
; DISEGNO SENZA SFARFALLIO: si compone un rettangolo fuori schermo
; (fondo dalle tile + sprite) e lo si copia a video in un solo passaggio
; ============================================================================
aggiorna:                       ; ridisegna le entita' cambiate
        CLR n_rett
        LDX #ents
        LDA #MAX_ENT
        STA u_cnt
ag_lp:
        STX ag_ent
        TST forza
        BEQ ag_cfr
        LDD E_NF,X
        BNE ag_si
        LDD E_OF,X
        BNE ag_si
        BRA ag_nx
ag_cfr:
        LDD E_NX,X
        CMPD E_OX,X
        BNE ag_si
        LDD E_NY,X
        CMPD E_OY,X
        BNE ag_si
        LDD E_NF,X
        CMPD E_OF,X
        BEQ ag_nx
ag_si:
        BSR ag_uno
        LDX ag_ent
        LDD E_NX,X
        STD E_OX,X
        LDD E_NY,X
        STD E_OY,X
        LDD E_NF,X
        STD E_OF,X
ag_nx:
        JSR snd_poll
        LDX ag_ent
        LEAX E_SIZE,X
        DEC u_cnt
        BNE ag_lp
        CLR forza
        RTS

ag_uno:                         ; unione dei rettangoli vecchio e nuovo
        BSR box_vuoto
        BSR box_vecchio
        BSR box_nuovo
        LBSR box_chiudi
        BCS ag_due
        LBRA render
ag_due:                         ; troppo lontani: due rettangoli separati
        BSR box_vuoto
        BSR box_vecchio
        LBSR box_chiudi
        LBSR render
        BSR box_vuoto
        BSR box_nuovo
        BSR box_chiudi
        LBRA render

box_vuoto:
        LDD #$7FFF
        STD ux0
        STD uy0
        LDD #$8000
        STD ux1
        STD uy1
        RTS
box_vecchio:
        LDX ag_ent
        LDU E_OF,X
        BEQ bx_rts
        LDD E_OX,X
        STD bpx
        LDD E_OY,X
        STD bpy
        BRA box_agg
box_nuovo:
        LDX ag_ent
        LDU E_NF,X
        BEQ bx_rts
        LDD E_NX,X
        STD bpx
        LDD E_NY,X
        STD bpy
box_agg:
        LDB ,U
        SEX
        ADDD bpx
        CMPD ux0
        BGE ba_1
        STD ux0
ba_1:
        ADDB 2,U
        ADCA #0
        CMPD ux1
        BLE ba_2
        STD ux1
ba_2:
        LDB 1,U
        SEX
        ADDD bpy
        CMPD uy0
        BGE ba_3
        STD uy0
ba_3:
        ADDB 3,U
        ADCA #0
        CMPD uy1
        BLE bx_rts
        STD uy1
bx_rts:
        RTS

; ritaglia sullo schermo -> rc0, rcw, ry0, rh (rcw=0: niente). C=1 se troppo grande
box_chiudi:
        CLR rcw
        LDD ux0
        BPL bc_1
        LDD #0
        STD ux0
bc_1:
        LDD ux1
        CMPD #320
        BLE bc_2
        LDD #320
        STD ux1
bc_2:
        CMPD ux0
        BLE bc_vuoto
        LDD uy0
        BPL bc_3
        LDD #0
        STD uy0
bc_3:
        LDD uy1
        CMPD #200
        BLE bc_4
        LDD #200
        STD uy1
bc_4:
        CMPD uy0
        BLE bc_vuoto
        TST forza
        BEQ bc_5
        LDB uy0+1
        ANDB #$F8
        STB uy0+1
        LDD uy1
        ADDD #7
        ANDB #$F8
        STD uy1
bc_5:
        LDD uy1
        SUBD uy0
        CMPD #BF_H
        BHI bc_grande
        STB rh
        LDA uy0+1
        STA ry0
        LDD ux0
        LSRA
        RORB
        LSRA
        RORB
        LSRA
        RORB
        STB rc0
        LDD ux1
        ADDD #7
        LSRA
        RORB
        LSRA
        RORB
        LSRA
        RORB
        SUBB rc0
        CMPB #BF_W
        BHI bc_grande
        STB rcw
bc_vuoto:
        ANDCC #$FE
        RTS
bc_grande:
        ORCC #$01
        RTS

render:
        TST rcw
        BEQ rn_rts
        INC n_rett
        BSR fondo
        JSR snd_poll
        LDB rc0
        LDA #8
        MUL
        STD rc0_x8
        LDX #ents+E_SIZE        ; prima i nemici, il cavaliere sopra
        LDA #MAX_ENT-1
        STA t_cnt
rn_lp:
        LDU E_NF,X              ; salta entita' spente/nascoste
        BEQ rn_nx
        STX rn_ent
        JSR disegna_ent_u
        LDX rn_ent
rn_nx:
        JSR snd_poll
        LEAX E_SIZE,X
        DEC t_cnt
        BNE rn_lp
        LDX #ents
        LDU E_NF,X
        BEQ rn_copy
        JSR disegna_ent_u
rn_copy:
        JSR snd_poll
        LBRA copia_video
rn_rts:
        RTS

; fondo del rettangolo dalle tile (per strisce di riga): buffer interlacciato (forme, +10 colori)
fondo:
        LDA ry0
        LSRA
        LSRA
        LSRA
        LDB #40
        MUL
        ADDB rc0
        ADCA #0
        ADDD #screen_buf
        STD sb_ptr
        LDD #bf_f
        STD dst
        TFR D,Y
        LDA ry0
        STA fy
        LDA rh
        STA fn
fo_trow:
        JSR snd_poll
        LDA fy
        ANDA #7
        LBNE fo_tr_parz
        LDA fn
        CMPA #8
        LBLO fo_tr_parz0
        ; --- Striscia completa da 8 righe (y_off == 0, fn >= 8)
        SUBA #8
        STA fn
        LDA fy
        ADDA #8
        STA fy
        LDB rcw
        STB c_cnt
        LDU sb_ptr
fo_full_col:
        LDB ,U+
        BNE fo_full_nz
        CLRA
        LDB col0
        LEAX 80,Y
        STA 0,Y
        STB 10,Y
        STA 20,Y
        STB 30,Y
        STA 40,Y
        STB 50,Y
        STA 60,Y
        STB 70,Y
        STA 0,X
        STB 10,X
        STA 20,X
        STB 30,X
        STA 40,X
        STB 50,X
        STA 60,X
        STB 70,X
fo_full_nxt:
        LEAY 1,Y
        DEC c_cnt
        BNE fo_full_col
        BRA fo_full_done
fo_full_nz:
        TFR B,A
        LDX cur_col_128
        EORB #$80
        LDB B,X
        STB f_col
        LDB #8
        MUL
        ADDD cur_chs
        JSR glifo               ; X = copia del carattere (dal banco 5)
        LDB f_col
        LDA 0,X
        STA 0,Y
        STB 10,Y
        LDA 1,X
        STA 20,Y
        STB 30,Y
        LDA 2,X
        STA 40,Y
        STB 50,Y
        LDA 3,X
        STA 60,Y
        STB 70,Y
        LDA 4,X
        STA 80,Y
        STB 90,Y
        LDA 5,X
        STA 100,Y
        STB 110,Y
        LDA 6,X
        STA 120,Y
        STB 130,Y
        LDA 7,X
        STA 140,Y
        STB 150,Y
        BRA fo_full_nxt
fo_full_done:
        TST fn
        BEQ fo_rts
        LDD sb_ptr
        ADDD #40
        STD sb_ptr
        LDD dst
        ADDD #BF_STR*8
        STD dst
        TFR D,Y
        LBRA fo_trow
fo_rts:
        RTS

fo_tr_parz0:
        CLRA
fo_tr_parz:
        STA tmp                 ; y_off (0..7)
        NEGA
        ADDA #8                 ; righe rimaste nel carattere
        CMPA fn
        BLS fo_p_n
        LDA fn
fo_p_n:
        STA tmp+1               ; n_righe in questa striscia (1..8)
        LDB fy
        ADDB tmp+1
        STB fy
        LDB fn
        SUBB tmp+1
        STB fn
        LDB rcw
        STB c_cnt
        LDU sb_ptr
fo_parz_col:
        LDB ,U+
        BEQ fo_parz_z
        TFR B,A
        LDX cur_col_128
        EORB #$80
        LDB B,X
        STB f_col
        LDB #8
        MUL
        ADDD cur_chs
        JSR glifo
        LDB tmp
        ABX
        LDB tmp+1
        STB l_cnt
        LDB f_col
        PSHS Y
fo_pr_nz:
        LDA ,X+
        STA ,Y
        STB 10,Y
        LEAY BF_STR,Y
        DEC l_cnt
        BNE fo_pr_nz
        PULS Y
        LEAY 1,Y
        DEC c_cnt
        BNE fo_parz_col
        BRA fo_parz_done
fo_parz_z:
        LDA tmp+1
        STA l_cnt
        CLRA
        LDB col0
        PSHS Y
fo_pr_z:
        STA ,Y
        STB 10,Y
        LEAY BF_STR,Y
        DEC l_cnt
        BNE fo_pr_z
        PULS Y
        LEAY 1,Y
        DEC c_cnt
        BNE fo_parz_col
fo_parz_done:
        TST fn
        LBEQ fo_rts
        LDD sb_ptr
        ADDD #40
        STD sb_ptr
        LDA tmp+1
        LDB #BF_STR
        MUL
        ADDD dst
        STD dst
        TFR D,Y
        LBRA fo_trow

disegna_ent_u:                  ; X = entita', U = E_NF,X (!= 0)
        LDD E_NX,X
        STD bpx
        LDD E_NY,X
        STD bpy
        LDA E_COL,X
        STA p_col
        LDA 4,U
        STA p_n
        LEAU 5,U
de_lp:
        PSHS U
        BSR disegna_parte
        PULS U
        LEAU 5,U
        DEC p_n
        BNE de_lp
        RTS

; U = parte (dx, dy, flag, blocco)
disegna_parte:
        LDA 2,U
        STA p_fl
        LDB ,U
        SEX
        ADDD bpx
        SUBD rc0_x8             ; x relativa al rettangolo
        CMPD #-23
        LBLT dp_fuori
        CMPD #BF_W*8
        LBGE dp_fuori
        STB relx
        LDB 1,U
        SEX
        ADDD bpy
        SUBB ry0
        SBCA #0                 ; y relativa
        CMPD #-20
        LBLT dp_fuori
        CMPD #BF_H
        LBGE dp_fuori
        STB rely
        CMPB rh
        LBGE dp_fuori
        LDX 3,U                 ; blocco grafico
        CLRA                    ; prima riga da disegnare
        TSTB
        BPL dp_r0
        NEGB
        TFR B,A
dp_r0:
        STA r0
        LDB #3
        MUL
        LEAX D,X
        STX src
        LDA rh
        SUBA rely               ; righe disponibili (rh <= 80)
        CMPA #21
        BLS dp_r1
        LDA #21
dp_r1:
        SUBA r0
        BLS dp_fuori
        STA r_cnt
        LDA relx
        TFR A,B
        ANDB #7
        LDX #mul_tab
        LDB B,X
        STB mulv
        ASRA
        ASRA
        ASRA
        STA colb                ; colonna (anche negativa) nel rettangolo
        CLRB                    ; k0
        TSTA
        BPL dp_k0
        NEGA
        TFR A,B
dp_k0:
        STB k0
        LDA rcw
        SUBA colb
        CMPA #4                 ; confronti con segno: il blocco puo' stare
        BLE dp_k1               ; tutto a destra del rettangolo
        LDA #4
dp_k1:
        SUBA k0
        BLE dp_fuori
        STA kn
        LDA rely
        ADDA r0
        LDB #BF_STR
        MUL
        ADDD #bf_f
        TFR D,Y
        LDB colb
        ADDB k0
        LEAY B,Y
        LDU src

        TST k0
        BNE dp_clip
        TST mulv
        BEQ dp_chk_0
        LDA kn
        CMPA #4
        BNE dp_clip
        LDA p_fl
        BITA #1
        LBNE dp_fast_sh_rev
        LBRA dp_fast_sh
dp_chk_0:
        LDA kn
        CMPA #3
        BLO dp_clip
        LDA p_fl
        BITA #1
        LBNE dp_fast_0_rev
        BRA dp_fast_0
dp_fuori:
        RTS

; --- Percorso generico clippato (bordi schermo) ---------------------------
dp_clip:
        STY dst
        STX tmp                 ; libero X per mtab
dp_cl_riga:
        LDU src
        LDD ,U
        BNE dp_cl_piena
        LDA 2,U
        LBEQ dp_cl_avanti
dp_cl_piena:
        LDA p_fl
        JSR leggi_m
        JSR leggi_f
        CLR lm+3
        TST mulv
        BEQ dp_cl_ns
        LDX #lm
        JSR sposta
        LDX #lf
        JSR sposta
dp_cl_ns:
        LDX dst
        LDU #lm
        LDB k0
        LEAU B,U
        LDB kn
dp_cl_k:
        LDA ,U
        BEQ dp_cl_salta
        COMA
        ANDA ,X
        ORA 4,U                 ; lf = lm + 4
        STA ,X
        LDA 4,U
        BEQ dp_cl_salta
        LDA p_col
        STA BF_C_OFF,X
dp_cl_salta:
        LEAX 1,X
        LEAU 1,U
        DECB
        BNE dp_cl_k
dp_cl_avanti:
        LDD dst
        ADDD #BF_STR
        STD dst
        LDD src
        ADDD #3
        STD src
        DEC r_cnt
        BNE dp_cl_riga
        RTS

; --- Fast path 1: non clippato, allineato (mulv == 0), dritto ------------
dp_fast_0:
        LDX #mtab+128
df0_row:
        LDD ,U
        BNE df0_go
        LDA 2,U
        BEQ df0_next
df0_go:
        LDB ,U
        BEQ df0_m1
        EORB #$80
        LDA B,X
        COMA
        ANDA ,Y
        STA ,Y
df0_m1:
        LDB 1,U
        BEQ df0_m2
        EORB #$80
        LDA B,X
        COMA
        ANDA 1,Y
        STA 1,Y
df0_m2:
        LDB 2,U
        BEQ df0_form
        EORB #$80
        LDA B,X
        COMA
        ANDA 2,Y
        STA 2,Y
df0_form:
        LDB ,U
        ANDB #$AA
        BEQ df0_f1
        EORB #$80
        LDA B,X
        BEQ df0_f1
        ORA ,Y
        STA ,Y
        LDA p_col
        STA 10,Y
df0_f1:
        LDB 1,U
        ANDB #$AA
        BEQ df0_f2
        EORB #$80
        LDA B,X
        BEQ df0_f2
        ORA 1,Y
        STA 1,Y
        LDA p_col
        STA 11,Y
df0_f2:
        LDB 2,U
        ANDB #$AA
        BEQ df0_fend
        EORB #$80
        LDA B,X
        BEQ df0_fend
        ORA 2,Y
        STA 2,Y
        LDA p_col
        STA 12,Y
df0_fend:
df0_next:
        LEAY BF_STR,Y
        LEAU 3,U
        DEC r_cnt
        BNE df0_row
        RTS

; --- Fast path 2: non clippato, allineato (mulv == 0), specchiato --------
dp_fast_0_rev:
        LDX #mtab_r+128
df0r_row:
        LDD ,U
        BNE df0r_go
        LDA 2,U
        BEQ df0r_next
df0r_go:
        LDB 2,U
        BEQ df0r_m1
        EORB #$80
        LDA B,X
        COMA
        ANDA ,Y
        STA ,Y
df0r_m1:
        LDB 1,U
        BEQ df0r_m2
        EORB #$80
        LDA B,X
        COMA
        ANDA 1,Y
        STA 1,Y
df0r_m2:
        LDB ,U
        BEQ df0r_form
        EORB #$80
        LDA B,X
        COMA
        ANDA 2,Y
        STA 2,Y
df0r_form:
        LDB 2,U
        ANDB #$AA
        BEQ df0r_f1
        EORB #$80
        LDA B,X
        BEQ df0r_f1
        ORA ,Y
        STA ,Y
        LDA p_col
        STA 10,Y
df0r_f1:
        LDB 1,U
        ANDB #$AA
        BEQ df0r_f2
        EORB #$80
        LDA B,X
        BEQ df0r_f2
        ORA 1,Y
        STA 1,Y
        LDA p_col
        STA 11,Y
df0r_f2:
        LDB ,U
        ANDB #$AA
        BEQ df0r_fend
        EORB #$80
        LDA B,X
        BEQ df0r_fend
        ORA 2,Y
        STA 2,Y
        LDA p_col
        STA 12,Y
df0r_fend:
df0r_next:
        LEAY BF_STR,Y
        LEAU 3,U
        DEC r_cnt
        BNE df0r_row
        RTS

; --- Fast path 3: non clippato, shift 1..7, dritto -----------------------
dp_fast_sh:
        LDX #mtab+128
dfsh_row:
        LDD ,U
        BNE dfsh_go
        LDA 2,U
        LBEQ dfsh_next
dfsh_go:
        CLR c2
        LDB 2,U
        BEQ dfsh_m1
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        STA c2
        TSTB
        BEQ dfsh_m1
        COMB
        ANDB 3,Y
        STB 3,Y
dfsh_m1:
        CLR c1
        LDB 1,U
        BEQ dfsh_m1_c2
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        STA c1
        ORB c2
        BRA dfsh_m1_w
dfsh_m1_c2:
        LDB c2
dfsh_m1_w:
        BEQ dfsh_m0
        COMB
        ANDB 2,Y
        STB 2,Y
dfsh_m0:
        LDB ,U
        BEQ dfsh_m0_c1
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        ORB c1
        BEQ dfsh_m0_hi
        COMB
        ANDB 1,Y
        STB 1,Y
dfsh_m0_hi:
        TSTA
        BEQ dfsh_form
        COMA
        ANDA ,Y
        STA ,Y
        BRA dfsh_form
dfsh_m0_c1:
        LDB c1
        BEQ dfsh_form
        COMB
        ANDB 1,Y
        STB 1,Y
dfsh_form:
        CLR c2
        LDB 2,U
        ANDB #$AA
        BEQ dfsh_f1
        EORB #$80
        LDB B,X
        BEQ dfsh_f1
        LDA mulv
        MUL
        STA c2
        TSTB
        BEQ dfsh_f1
        ORB 3,Y
        STB 3,Y
        LDA p_col
        STA 13,Y
dfsh_f1:
        CLR c1
        LDB 1,U
        ANDB #$AA
        BEQ dfsh_f1_c2
        EORB #$80
        LDB B,X
        BEQ dfsh_f1_c2
        LDA mulv
        MUL
        STA c1
        ORB c2
        BRA dfsh_f1_w
dfsh_f1_c2:
        LDB c2
dfsh_f1_w:
        BEQ dfsh_f0
        ORB 2,Y
        STB 2,Y
        LDA p_col
        STA 12,Y
dfsh_f0:
        LDB ,U
        ANDB #$AA
        BEQ dfsh_f0_c1
        EORB #$80
        LDB B,X
        BEQ dfsh_f0_c1
        LDA mulv
        MUL
        ORB c1
        BEQ dfsh_f0_hi
        ORB 1,Y
        STB 1,Y
        LDB p_col
        STB 11,Y
dfsh_f0_hi:
        TSTA
        BEQ dfsh_fend
        ORA ,Y
        STA ,Y
        LDA p_col
        STA 10,Y
        BRA dfsh_fend
dfsh_f0_c1:
        LDB c1
        BEQ dfsh_fend
        ORB 1,Y
        STB 1,Y
        LDA p_col
        STA 11,Y
dfsh_fend:
dfsh_next:
        LEAY BF_STR,Y
        LEAU 3,U
        DEC r_cnt
        LBNE dfsh_row
        RTS

; --- Fast path 4: non clippato, shift 1..7, specchiato -------------------
dp_fast_sh_rev:
        LDX #mtab_r+128
dfshr_row:
        LDD ,U
        BNE dfshr_go
        LDA 2,U
        LBEQ dfshr_next
dfshr_go:
        CLR c2
        LDB ,U
        BEQ dfshr_m1
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        STA c2
        TSTB
        BEQ dfshr_m1
        COMB
        ANDB 3,Y
        STB 3,Y
dfshr_m1:
        CLR c1
        LDB 1,U
        BEQ dfshr_m1_c2
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        STA c1
        ORB c2
        BRA dfshr_m1_w
dfshr_m1_c2:
        LDB c2
dfshr_m1_w:
        BEQ dfshr_m0
        COMB
        ANDB 2,Y
        STB 2,Y
dfshr_m0:
        LDB 2,U
        BEQ dfshr_m0_c1
        EORB #$80
        LDB B,X
        LDA mulv
        MUL
        ORB c1
        BEQ dfshr_m0_hi
        COMB
        ANDB 1,Y
        STB 1,Y
dfshr_m0_hi:
        TSTA
        BEQ dfshr_form
        COMA
        ANDA ,Y
        STA ,Y
        BRA dfshr_form
dfshr_m0_c1:
        LDB c1
        BEQ dfshr_form
        COMB
        ANDB 1,Y
        STB 1,Y
dfshr_form:
        CLR c2
        LDB ,U
        ANDB #$AA
        BEQ dfshr_f1
        EORB #$80
        LDB B,X
        BEQ dfshr_f1
        LDA mulv
        MUL
        STA c2
        TSTB
        BEQ dfshr_f1
        ORB 3,Y
        STB 3,Y
        LDA p_col
        STA 13,Y
dfshr_f1:
        CLR c1
        LDB 1,U
        ANDB #$AA
        BEQ dfshr_f1_c2
        EORB #$80
        LDB B,X
        BEQ dfshr_f1_c2
        LDA mulv
        MUL
        STA c1
        ORB c2
        BRA dfshr_f1_w
dfshr_f1_c2:
        LDB c2
dfshr_f1_w:
        BEQ dfshr_f0
        ORB 2,Y
        STB 2,Y
        LDA p_col
        STA 12,Y
dfshr_f0:
        LDB 2,U
        ANDB #$AA
        BEQ dfshr_f0_c1
        EORB #$80
        LDB B,X
        BEQ dfshr_f0_c1
        LDA mulv
        MUL
        ORB c1
        BEQ dfshr_f0_hi
        ORB 1,Y
        STB 1,Y
        LDB p_col
        STB 11,Y
dfshr_f0_hi:
        TSTA
        BEQ dfshr_fend
        ORA ,Y
        STA ,Y
        LDA p_col
        STA 10,Y
        BRA dfshr_fend
dfshr_f0_c1:
        LDB c1
        BEQ dfshr_fend
        ORB 1,Y
        STB 1,Y
        LDA p_col
        STA 11,Y
dfshr_fend:
dfshr_next:
        LEAY BF_STR,Y
        LEAU 3,U
        DEC r_cnt
        LBNE dfshr_row
        RTS

; ============================================================================
; COPIA RETTANGOLO A VIDEO: srotolata con LDD/STD (per ogni riga colore+forme)
; ============================================================================
copia_video:
        LDB rcw
        DECB
        ASLB
        LDX #cp_c_tbl
        ABX
        LDD ,X
        STD cp_c_fn
        LDD 20,X
        STD cp_f_fn

        LDA ry0
        LDB #40
        MUL
        ADDB rc0
        ADCA #0
        TFR D,X                 ; VRAM
        LDU #bf_f
        LDA rh
        STA r_cnt
        PSHS CC
        ORCC #$50
        LDA PIA_SYS
        ANDA #$FE
        STA pia_col
        ORA #$01
        STA pia_for
cp_riga:
        LDA pia_col
        STA PIA_SYS
        LEAY BF_C_OFF,U
        JMP [cp_c_fn]

cp_c10: LDD 8,Y
        STD 8,X
cp_c8:  LDD 6,Y
        STD 6,X
cp_c6:  LDD 4,Y
        STD 4,X
cp_c4:  LDD 2,Y
        STD 2,X
cp_c2:  LDD ,Y
        STD ,X
        LDA pia_for
        STA PIA_SYS
        JMP [cp_f_fn]

cp_c9:  LDD 7,Y
        STD 7,X
cp_c7:  LDD 5,Y
        STD 5,X
cp_c5:  LDD 3,Y
        STD 3,X
cp_c3:  LDD 1,Y
        STD 1,X
cp_c1:  LDA ,Y
        STA ,X
        LDA pia_for
        STA PIA_SYS
        JMP [cp_f_fn]

cp_f10: LDD 8,U
        STD 8,X
cp_f8:  LDD 6,U
        STD 6,X
cp_f6:  LDD 4,U
        STD 4,X
cp_f4:  LDD 2,U
        STD 2,X
cp_f2:  LDD ,U
        STD ,X
cp_next:
        LEAU BF_STR,U
        LEAX 40,X
        DEC r_cnt
        BNE cp_riga
        PULS CC,PC

cp_f9:  LDD 7,U
        STD 7,X
cp_f7:  LDD 5,U
        STD 5,X
cp_f5:  LDD 3,U
        STD 3,X
cp_f3:  LDD 1,U
        STD 1,X
cp_f1:  LDA ,U
        STA ,X
        BRA cp_next

cp_c_tbl:
        FDB cp_c1,cp_c2,cp_c3,cp_c4,cp_c5,cp_c6,cp_c7,cp_c8,cp_c9,cp_c10
cp_f_tbl:
        FDB cp_f1,cp_f2,cp_f3,cp_f4,cp_f5,cp_f6,cp_f7,cp_f8,cp_f9,cp_f10

; ============================================================================
; EVENTI: oggetti, druido, pedane, trasformazioni
; ============================================================================
O_LAMP      EQU $80
O_COKE      EQU $40
O_TEL       EQU $20
O_TV        EQU $10
T_RANA      EQU 1
T_PALLA     EQU 15

; stanza, colonna, riga di raccolta, bit, riga, colonna, altezza, larghezza
oggetti:
        FCB 1,30,6,O_LAMP,9,29,3,2
        FCB 8,29,5,O_COKE,7,32,4,2
        FCB 14,4,17,O_TV,20,8,3,3
        FCB 27,27,6,O_TEL,8,30,2,3
oggetti_fine:

; A = nuova stanza o 0
eventi:
        LDA tr_fase
        LBNE ev_corso
        ; --- raccolta
        LDX #oggetti
ev_og:
        LDA room
        CMPA ,X
        BNE ev_og_nx
        LDA cx
        CMPA 1,X
        BNE ev_og_nx
        LDA cy
        CMPA 2,X
        BNE ev_og_nx
        LDA inv
        BITA 3,X
        BNE ev_og_nx
        ORA 3,X
        STA inv
        LDA #SFX_OGG
        JSR sfx_play
        LBSR cancella_ogg
        LBSR ridisegna_ogg
        LDA #1
        STA forza
        PSHS X
        TFR X,D
        SUBD #oggetti
        LSRB
        LSRB
        LSRB
        LDX #og_msg
        LDA B,X
        JSR mostra_msg
        JSR load_room           ; rimette la stanza com'era
        JSR togli_raccolti
        JSR draw_room
        LDA #1
        STA forza
        JSR calc_tutti
        JSR aggiorna
        PULS X
ev_og_nx:
        LEAX 8,X
        CMPX #oggetti_fine
        BLO ev_og
        ; --- pedane
        LDA room
        CMPA #2
        BNE ev_16
        TST ptype
        LBNE ev_no
        LDA suolo
        CMPA #$67
        BNE ev_no
        LDA inv
        BITA #O_LAMP
        BEQ ev_no
        LDA #1                  ; il druido lancia l'incantesimo
        STA tr_fase
        LDA #T_RANA
        STA tr_to
        LDA #80
        STA immune
        LDU #sp_druido
        JSR crea_ent
        STX spell_ent
        BRA ev_no
ev_16:
        CMPA #16
        BNE ev_12
        LDA suolo
        CMPA #$67
        BNE ev_no
        LDA inv
        BITA #O_TV
        BEQ ev_no
        LDA #7
        BRA ev_livello
ev_12:
        CMPA #12
        BNE ev_29
        LDA suolo
        CMPA #$67
        BNE ev_no
        LDA inv
        BITA #O_COKE
        BEQ ev_no
        LDA #19
        BRA ev_livello
ev_29:
        CMPA #29
        BNE ev_no
        LDA suolo
        CMPA #$A4
        BNE ev_no
        LDA inv
        BITA #O_TEL
        BEQ ev_no
        LDA #30
ev_livello:
        STA tr_next
        CLR tr_to               ; torna (o resta) cavaliere
        LBSR avvia_sbuffo
        BRA ev_no

ev_corso:
        CMPA #1
        BNE ev_no
        LDX spell_ent           ; finito lo script dell'incantesimo?
        TST E_FLG,X
        BNE ev_no
        LBSR avvia_sbuffo
ev_no:
        CLRA
        RTS

cancella_ogg:                   ; X = oggetto: azzera le celle in screen_buf
        LDA 4,X
        LDB #40
        MUL
        ADDB 5,X
        ADCA #0
        ADDD #screen_buf
        TFR D,U
        LDA 6,X
        STA og_h
co_r:
        LDB 7,X
        DECB
co_c:
        CLR B,U
        DECB
        BPL co_c
        LEAU 40,U
        DEC og_h
        BNE co_r
        RTS

ridisegna_ogg:                  ; X = oggetto: ridisegna a video le sue celle
        PSHS X
        LDA 6,X
        STA og_h
        LDA 4,X
        STA cel_r
rd_r:
        LDX ,S
        LDA 5,X
        STA cel_c
        LDA 7,X
        STA og_w
rd_c:
        BSR cella
        INC cel_c
        DEC og_w
        BNE rd_c
        INC cel_r
        DEC og_h
        BNE rd_r
        PULS X,PC

togli_raccolti:                 ; dopo load_room: via gli oggetti gia' presi
        LDX #oggetti
tr_lp:
        LDA room
        CMPA ,X
        BNE tr_nx
        LDA inv
        BITA 3,X
        BEQ tr_nx
        BSR cancella_ogg
tr_nx:
        LEAX 8,X
        CMPX #oggetti_fine
        BLO tr_lp
        RTS

; disegna la cella di caratteri (cel_r, cel_c) da screen_buf
cella:
        LDA cel_r
        LDB #40
        MUL
        ADDB cel_c
        ADCA #0
        ADDD #screen_buf
        TFR D,X
        LDB ,X                  ; codice
        LDX cur_col_128
        TFR B,A
        EORB #$80
        LDB B,X
        STB f_col
        LDB #8
        MUL
        ADDD cur_chs
        JSR glifo
        TFR X,U
        LDA cel_r               ; VRAM = riga*320 + colonna
        LDB #160
        MUL
        ASLB
        ROLA
        ADDB cel_c
        ADCA #0
        TFR D,X
        PSHS CC
        ORCC #$50
        LDA PIA_SYS
        ANDA #$FE               ; colore
        STA PIA_SYS
        LDA f_col
        STA ,X
        STA 40,X
        STA 80,X
        STA 120,X
        STA 160,X
        STA 200,X
        STA 240,X
        STA 280,X
        LDA PIA_SYS
        ORA #$01                ; forme
        STA PIA_SYS
        LDA ,U
        STA ,X
        LDA 1,U
        STA 40,X
        LDA 2,U
        STA 80,X
        LDA 3,U
        STA 120,X
        LDA 4,U
        STA 160,X
        LDA 5,U
        STA 200,X
        LDA 6,U
        STA 240,X
        LDA 7,U
        STA 280,X
        PULS CC,PC

; ---------------------------------------------------------------------------
avvia_sbuffo:                   ; il giocatore diventa uno sbuffo (tipo 21)
        LDA #2
        STA tr_fase
        LDA #T_SBUFFO
        STA ptype
        CLR frm
        CLR cnt
        CLR atk
        CLR jc
        CLR sink
        LDA #5
        STA immune
        RTS

; chiamata da tick_logic quando tr_fase <> 0. A = nuova stanza o 0
trasforma:
        LDA tr_fase
        CMPA #2
        BNE tf_fermo            ; incantesimo in volo: giocatore fermo
        LDA #5
        STA immune
        LDA #4
        STA an_dly
        CLR an_first
        LDA #3
        STA an_last
        LDA frm
        STA tf_old
        JSR anim
        BCC tf_fermo
        LDA tf_old
        CMPA #3
        BNE tf_fermo
        CLR tr_fase             ; sbuffo finito
        LDA tr_to
        STA ptype
        LDA #15                 ; posa ferma
        TST ptype
        BEQ tf_p
        LDA #3
tf_p:
        STA frm
        LDD py
        SUBD #$0200
        STD py
        STD cy
        LDD px
        STD cx
        CLR flg
        CLR pflg
        CLR vy
        LDA tr_next
        BEQ tf_resta
        CLR tr_next
        CMPA room
        BNE tf_cambia
tf_resta:
        TST tr_snap             ; nuovo livello: e' il punto di ripartenza
        BEQ tf_fermo
        CLR tr_snap
        JSR salva_stato
tf_fermo:
        CLRA
        RTS
tf_cambia:
        CMPA #30
        BEQ tf_finale
        LDU #inizio07
        CMPA #7
        BEQ tf_pos
        LDU #inizio19
tf_pos:
        STA tr_dest
        LDD ,U
        STD px
        STD cx
        LDD 2,U
        STD py
        STD cy
        LBSR avvia_sbuffo        ; secondo sbuffo nel punto di arrivo
        LDA #1
        STA tr_snap
        LDA tr_dest
        RTS
tf_finale:
        LDA #30
        STA tr_dest
        RTS

; ============================================================================
; SCORRIMENTO (stanze 3, 6, 9, 11, 25): le righe previste ruotano su se stesse,
; di un carattere ogni due passi
; ============================================================================
sc_prepara:                     ; all'ingresso nella stanza
        CLR sc_on
        CLR sc_pos
        CLR sc_half
        LDX #sc_stanze
        LDU #sc_righe
sp_lp:
        LDA room
        CMPA ,X+
        BEQ sp_si
        LEAU 25,U
        CMPX #sc_stanze+5
        BLO sp_lp
        RTS
sp_si:
        STU sc_ptr
        LDA #1
        STA sc_on
        TST vx                  ; entrando verso sinistra si parte dal fondo
        BPL sp_rts
        LDA #39
        STA sc_pos
sp_rts:
        RTS

; dopo il movimento: se il cavaliere arriva in colonna 19 si muove il mondo
scorri:
        TST sc_on
        BEQ sc_rts
        LDA cx
        CMPA #19
        BNE sc_rts
        LDD cx
        CMPD px
        BEQ sc_rts
        BLT sc_sin
        LDA sc_pos
        CMPA #39
        BHS sc_rts
        CLR sc_dir              ; si va a destra: il mondo va a sinistra
        BRA sc_vai
sc_sin:
        TST sc_pos
        BEQ sc_rts
        LDA #1
        STA sc_dir
sc_vai:
        LDD px
        STD cx
        LDA sc_half
        EORA #1
        STA sc_half
        BEQ sc_passo
sc_rts:
        RTS

sc_passo:
        TST sc_dir
        BNE sc_p1
        INC sc_pos
        BRA sc_p2
sc_p1:
        DEC sc_pos
sc_p2:
        LDX #ents+E_SIZE        ; entita': si spostano col fondo
        LDA #MAX_ENT-1
        STA t_cnt
sc_e:
        LDA E_X,X
        TST sc_dir
        BNE sc_e1
        DECA
        BRA sc_e2
sc_e1:
        INCA
sc_e2:
        STA E_X,X
        LEAX E_SIZE,X
        DEC t_cnt
        BNE sc_e
        ; celle (allineate) occupate da ogni entita' (rettangolo vecchio, ancora a video):
        ; le ridisegna "aggiorna" insieme allo sprite, senza cancellarlo prima
        LDA #1
        STA forza
        CLR kbn
        LDD #kb
        STD kbp
        LDX #ents
        LDA #MAX_ENT
        PSHS A
sc_kb_l:
        STX ag_ent
        JSR box_vuoto
        JSR box_vecchio
        JSR box_chiudi
        TST rcw
        BEQ sc_kb_n             ; spenta o troppo grande: nessuna cella protetta
        LDA rc0
        STA kc0
        ADDA rcw
        STA kc1
        LDA ry0
        LSRA
        LSRA
        LSRA
        STA kr0
        LDA ry0
        ADDA rh
        ADDA #7
        RORA                    ; 9 bit: il riporto rientra
        LSRA
        LSRA
        STA kr1
        LDY kbp
        LDA kc0
        STA ,Y+
        LDA kc1
        STA ,Y+
        LDA kr0
        STA ,Y+
        LDA kr1
        STA ,Y+
        STY kbp
        INC kbn
sc_kb_n:
        LDX ag_ent
        LEAX E_SIZE,X
        DEC ,S
        BNE sc_kb_l
        PULS A
sc_righe_all:
        CLR cel_r
sc_riga:
        LDX sc_ptr
        LDB cel_r
        TST B,X
        LBEQ sc_next
        LDA cel_r
        LDB #40
        MUL
        ADDD #screen_buf
        TFR D,Y
        STY sc_base
        TST sc_dir
        BNE rot_dx
        LDA ,Y                  ; ruota a sinistra (19 coppie + 1 byte)
        STA tmp
        LDA #19
        STA l_cnt
rot_s:
        LDD 1,Y
        STD ,Y++
        DEC l_cnt
        BNE rot_s
        LDA 1,Y
        STA ,Y+
        LDA tmp
        STA ,Y
        BRA sc_disegna
rot_dx:
        LDA 39,Y                ; ruota a destra (19 coppie + 1 byte)
        STA tmp
        LEAY 39,Y
        LDA #19
        STA l_cnt
rot_d:
        LDD -2,Y
        STD -1,Y
        LEAY -2,Y
        DEC l_cnt
        BNE rot_d
        LDA -1,Y
        STA ,Y
        LDA tmp
        STA -1,Y
sc_disegna:
        CLR rlc                 ; entita' che coprono questa riga di celle
        LDB kbn
        BEQ sc_dd
        LDX #kb
        LDY #rl
        LDA cel_r
sc_rb:
        CMPA 2,X
        BLO sc_rn
        CMPA 3,X
        BHS sc_rn
        STX ,Y++
        INC rlc
sc_rn:
        LEAX 4,X
        DECB
        BNE sc_rb
sc_dd:
        CLR cel_c
sc_cella:
        LDB rlc                 ; salta le celle coperte da una entita'
        BEQ sc_diff
        LDY #rl
        LDA cel_c
sc_t:
        LDX ,Y++
        CMPA ,X
        BLO sc_tn
        CMPA 1,X
        BLO sc_salta
sc_tn:
        DECB
        BNE sc_t
sc_diff:
        LDX sc_base             ; ridisegna solo se il codice e' cambiato
        LDB cel_c
        LDA B,X
        TST sc_dir
        BNE sc_prima
        DECB                    ; mondo a sinistra: prima c'era il vicino sx
        BPL sc_cfr
        LDB #39
        BRA sc_cfr
sc_prima:
        INCB
        CMPB #40
        BLO sc_cfr
        CLRB
sc_cfr:
        CMPA B,X
        BEQ sc_salta
        JSR cella
sc_salta:
        INC cel_c
        LDA cel_c
        CMPA #40
        BLO sc_cella
sc_next:
        INC cel_r
        LDA cel_r
        CMPA #25
        LBLO sc_riga
        RTS

; ============================================================================
; SUONO: PSG SN76489 a $A7FF (porta singola) [DA VERIFICARE: protocollo e clock]
;   tono: byte 1 cc 0 dddd, poi 0 x dddddd (10 bit di divisore)
;   volume: 1 cc 1 vvvv (0 = massimo, 15 = spento); rumore: 1 11 0 0 f nn
; Canali: 0 = melodia, 1 = basso, 2 = effetti (anche base del rumore), 3 = rumore
; ============================================================================
psg_zitto:                      ; tutti i canali spenti
        LDA #$9F
        PSGA
        LDA #$BF
        PSGA
        LDA #$DF
        PSGA
        LDA #$FF
        PSGA
        RTS

snd_init:
        CLR tel_on
        CLR fi_cnt
        CLR fi_fr
        CLR fi_room
        IFNE SND_DAC
        CLR fx_air
        CLR DAC
        ENDC
        LDA #$80
        STA v0+3
        LDA #$A0
        STA v1+3
        LDA #$C0
        STA v2+3
snd_stop:
        CLR mus_on
        CLR tel_on
        CLR sf_dur
        BRA psg_zitto

psg_tono:                       ; D = divisore, pch = canale
        PSHS D
        TFR B,A
        ANDA #$0F
        ORA pch
        PSGA
        PULS D
        LSRA
        RORB
        LSRA
        RORB
        LSRA
        RORB
        LSRA
        RORB
        ANDB #$3F
        PSGB
        RTS

; --- musica: 3 voci, flusso di byte  nota(5 bit) | durata(3 bit)
;   nota 0 = pausa, 1..28 = tab_div, 31 = legato (prolunga la nota precedente)
;   $E8 src.w n = ripete n byte gia' scritti in src, $F0 = fine
;   durata = tab_dur[codice] quadri da 20 ms (come il SID originale a 50 Hz)
mus_play:                       ; A = 1 ripete; X, Y, U = voci 0, 1, 2 (0 = voce muta)
        IFNE SND_DAC
        RTS                     ; col DAC niente musica
        ENDC
        PSHS CC
        ORCC #$10
        STA mus_loop
        STX v0
        STX v0+4
        STY v1
        STY v1+4
        STU v2
        STU v2+4
        LDD #tab_div-2
        STD mus_tab
        CLR tel_on
        LDX #v0
        BSR mp_i
        LDX #v1
        BSR mp_i
        LDX #v2
        BSR mp_i
        LDA #1
        STA mus_on
        PULS CC,PC
mp_i:
        CLR 2,X
        CLR 7,X
        CLR 11,X
        LDA #15
        STA 6,X
        LDA #1
        STA 8,X
        RTS

vc_tick:                        ; X = stato della voce
        DEC 2,X
        BPL vc_env
vc_next:
        LDU ,X
        BEQ vc_rts              ; voce muta
        LDA ,U+
        CMPA #$F0
        LBEQ vc_fine
        CMPA #$E8
        BEQ vc_cpy
        STU ,X
        TST 11,X                ; dentro una ripetizione?
        BEQ vc_ent
        DEC 11,X
        BNE vc_ent
        LDU 9,X                 ; ripetizione finita: torna dopo il comando
        STU ,X
vc_ent:
        TFR A,B
        ANDB #7
        LDY #tab_dur
        LDB B,Y
        DECB
        STB 2,X
        LSRA
        LSRA
        LSRA
        BEQ vc_paus
        CMPA #31
        BEQ vc_env              ; legato: nessuna nuova nota
        ASLA
        LDB 3,X
        STB pch
        LDY mus_tab
        LDD A,Y
        PSHS X
        LBSR psg_tono
        PULS X
        CLR 6,X                 ; volume massimo
        LDA #1
        STA 7,X                 ; tenuta
        LDA #32
        STA 8,X
        BRA vc_vol
vc_paus:
        CLR 7,X                 ; rilascio
        LDA #3
        STA 8,X
vc_env:
        DEC 8,X
        BNE vc_vol
        LDA #3
        TST 7,X
        BEQ vc_er
        LDA #32
vc_er:
        STA 8,X
        LDA 6,X
        CMPA #15
        BEQ vc_vol
        INC 6,X
vc_vol:
        LDA 6,X
        ORA 3,X
        ORA #$10
        PSGA
vc_rts:
        RTS
vc_cpy:                         ; $E8 src.w n
        LDD ,U++
        PSHS D
        LDB ,U+
        STB 11,X
        STU 9,X
        PULS U
        STU ,X
        LBRA vc_next
vc_fine:
        TST mus_loop
        BEQ vc_stop
        LDU 4,X                 ; riparte dall'inizio
        STU ,X
        CLR 11,X
        LBRA vc_next
vc_stop:
        LDU #0
        STU ,X
        LDA 3,X
        ORA #$1F
        PSGA
        RTS

mus_tick:
        TST mus_on
        BEQ mt_rts
        LDA #BANCO_DATI         ; flussi e tabelle sono nel banco 6 ($6000..$9FFF)
        STA BANCO_REG           ; (tutto il codice che gira qui sta sotto $6000)
        LDX #v0
        LBSR vc_tick
        LDX #v1
        LBSR vc_tick
        LDX #v2
        LBSR vc_tick
        LDA #BANCO_DEF
        STA bank_cur
        STA BANCO_REG
mt_rts:
        RTS

; --- effetti sul canale 2 (e sul rumore)
sfx_play:                       ; A = numero effetto; conserva i registri
        IFNE SND_DAC
        LBRA dac_fx
        ENDC
        TST tel_on
        BEQ sp_go
        RTS                     ; mentre suona il telefono gli effetti tacciono (originale $8365)
sp_go:
        PSHS CC,D,X,Y,U
        ORCC #$10               ; senza IRQ finche' lo stato dell'effetto non e' completo
        LDB #6
        MUL
        ADDD #tab_sfx
        TFR D,X
        LDD ,X
        STD sf_div
        LDA 2,X
        STA sf_step
        LDA 3,X
        STA sf_dur
        STA sf_tot
        LDA 5,X
        STA sf_sh
        LDA #$D0
        TST 4,X
        BEQ sp_t
        LDA #$DF                ; rumore bianco, frequenza dal canale 2
        PSGA
        LDA #$E7
        PSGA
        LDA #$F0
sp_t:
        STA sf_noi
        PULS CC,D,X,Y,U,PC

sfx_tick:
        LDA sf_dur
        BEQ st_rts
        DECA
        STA sf_dur
        BEQ st_off
        LDB sf_step
        SEX
        ADDD sf_div
        STD sf_div
        LDA #$C0
        STA pch
        LBSR psg_tono
        LDA sf_tot
        SUBA sf_dur
        LDB sf_sh
        BEQ st_s
st_sl:
        LSRA
        DECB
        BNE st_sl
st_s:
        CMPA #15
        BLS st_v
        LDA #15
st_v:
        ORA sf_noi
        PSGA
st_rts:
        RTS
st_off:
        LDA #$DF
        PSGA
        LDA #$FF
        PSGA
        RTS

snd_tick:
        IFNE SND_IRQ
        RTS                     ; col SND_IRQ il tick lo da' l'handler
snd_tick_r:
        ENDC
        BSR sfx_tick
        LBRA mus_tick

        IFNE SND_IRQ
irq_snd:                        ; handler IRQ: i registri sono gia' salvati dal 6809 (RTI li ripristina)
        TST JOY_IRQ
        BNE ir_no               ; IRQ provocato dalla lettura del joystick: scartato
        LDA IRQ_FLG
        BPL ir_no               ; non e' il quadro a 50 Hz: scartato
        LDA IRQ_ACK             ; conferma
        LDA #DP_PAGE
        TFR A,DP
        LDA vs_frm              ; quadri contati (l'animazione del titolo li consuma)
        CMPA #8
        BHS ir_nf
        INC vs_frm
ir_nf:
        LDA bank_cur
        PSHS A
        JSR snd_tick_r
        PULS A                  ; il tick ha usato il banco 6: si torna a quello del codice interrotto
        STA bank_cur
        STA BANCO_REG
ir_no:
        CLR JOY_IRQ
        RTI
        ENDC

; --- stanza 28: col telefono nell inventario parte la melodia (originale $670E -> $A72C), in ciclo
;     finche' non si cambia stanza o si muore (snd_stop). Solo PSG.
telefono:
        IFEQ SND_DAC
        LDA room
        CMPA #28
        BNE tf_rts
        TST tel_on
        BNE tf_rts
        LDA inv
        BITA #O_TEL
        BEQ tf_rts
        PSHS CC
        ORCC #$10               ; nessun tick tra mus_play e la tabella del telefono
        LDA #1
        LDX #tel_v0
        LDY #tel_v1
        LDU #tel_v2
        JSR mus_play
        LDD #tab_divT-2
        STD mus_tab
        LDA #1
        STA tel_on
        PULS CC
        ENDC
tf_rts:
        RTS

fiamma:                         ; stanze 21, 22, 27, 29: i caratteri $E0/$E1 cambiano fotogramma ogni 4 tick
        LDA room
        CMPA #21
        BEQ fi_si
        CMPA #22
        BEQ fi_si
        CMPA #27
        BEQ fi_si
        CMPA #29
        BNE fi_rts
fi_si:
        CMPA fi_room
        BEQ fi_ok
        STA fi_room
        BSR fi_cerca
        CLR fi_cnt
fi_ok:
        INC fi_cnt
        LDA fi_cnt
        CMPA #4
        BLO fi_rts
        CLR fi_cnt
        LDA fi_fr
        EORA #$10
        STA fi_fr
        LDX #fiamma_dati
        LDB fi_fr
        ABX
        LDY #fi_buf
        LDB #16
fi_c1:
        LDA ,X+
        STA ,Y+
        DECB
        BNE fi_c1
        LDA #BANCO_CHS          ; i due caratteri ($E0, $E1) dell'insieme B sono nel banco 5
        STA bank_cur
        STA BANCO_REG
        LDX #fi_buf
        LDY #charset_b+$700
        LDB #16
fi_c2:
        LDA ,X+
        STA ,Y+
        DECB
        BNE fi_c2
        LDA #BANCO_DEF
        STA bank_cur
        STA BANCO_REG
        LDB fi_n
        BEQ fi_rts
        LDX #fi_lst
fi_d:
        LDA ,X+
        STA cel_r
        LDA ,X+
        STA cel_c
        PSHS B,X
        JSR cella
        PULS B,X
        DECB
        BNE fi_d
        LDA #1
        STA forza               ; gli sprite sopra le celle ridisegnate si ridisegnano
fi_rts:
        RTS

fi_cerca:                       ; riempie fi_lst con le celle $E0/$E1 di screen_buf
        CLR fi_n
        LDX #screen_buf
        LDY #fi_lst
        CLRB
fc_r:
        CLRA
fc_c:
        PSHS A
        LDA ,X+
        CMPA #$E0
        BEQ fc_t
        CMPA #$E1
        BNE fc_n
fc_t:
        LDA fi_n
        CMPA #8
        BHS fc_n
        STB ,Y+
        LDA ,S
        STA ,Y+
        INC fi_n
fc_n:
        PULS A
        INCA
        CMPA #40
        BLO fc_c
        INCB
        CMPB #25
        BLO fc_r
        RTS

glifo:                          ; D = indirizzo del carattere nel banco 5 -> X = copia in glb; conserva Y,U
        TFR D,X
        LDA #BANCO_CHS
        STA bank_cur
        STA BANCO_REG
        LDD ,X
        STD glb
        LDD 2,X
        STD glb+2
        LDD 4,X
        STD glb+4
        LDD 6,X
        STD glb+6
        LDA #BANCO_DEF
        STA bank_cur
        STA BANCO_REG
        LDX #glb
        RTS

snd_poll:                       ; chiamata durante il disegno: ogni quadro (fronte 1->0 di INITN) fa avanzare la musica
        TST vs_en
        BEQ sq_rts
        PSHS CC,D,X,Y,U
        LDA VSYNC_REG
        ANDA #$80
        TFR A,B
        EORB vs_prev
        BEQ sq_x                ; nessun cambio
        STA vs_prev
        TSTA
        BNE sq_x                ; fronte di salita: ignorato
        INC vs_frm
        JSR snd_tick
sq_x:
        PULS CC,D,X,Y,U
sq_rts:
        RTS

snd_wait:                       ; X = numero di blocchi da circa 16 ms
        STX sw_n
sw_l:
        JSR snd_tick
        LDY #TICK_DLY           ; un quadro del SID originale
sw_d:
        LEAY -1,Y
        BNE sw_d
        LDX sw_n
        LEAX -1,X
        STX sw_n
        BNE sw_l
        RTS

game_over:
        LDS #STACK_TOP
        LDA #0
        LDX #jing_over
        LDY #0
        LDU #0
        JSR mus_play
        LDX #120
        JSR snd_wait
title_new:
        LDS #STACK_TOP
        JSR title_screen
        LBRA new_game

; ============================================================================
; SCHERMATA INIZIALE (come l'originale, senza striscioni): stanza 31 (rampicanti)
;  1) uccelli in formazione a V attraversano lo schermo
;  2) due uccelli attraversano lo schermo
; Gli script di movimento sono quelli originali (1 quadro = 20 ms, 50 Hz); ogni passo
; disegnato esegue TITOLO_VEL quadri. Si esce con il fuoco.
; ============================================================================
mtr_init:                       ; mtab_r[i] = mtab[i] con i bit invertiti
        LDX #mtab
        LDU #mtab_r
mi_l:
        LDA ,X+
        LDB #1
mi_b:
        LSRA
        ROLB
        BCC mi_b
        STB ,U+
        CMPX #mtab+256
        BNE mi_l
        RTS

title_screen:
        CLR god_ch
        CLR ts_ok
        CLR ts_mov
        LDA #1
        LDX #mus_v0
        LDY #mus_v1
        LDU #mus_v2
        JSR mus_play
        CLR vs_bad
        CLR vs_frm
        CLR vs_prev
        IFEQ SND_IRQ
        LDA #1
        STA vs_en
        ENDC
        LDA #31
        STA room
        BSR ts_scena
ts_a1:                          ; scena 1
        BSR ts_passo
        BCS ts_via
        TST ents+E_SIZE+E_FLG   ; il primo uccello e' uscito: scena 2
        BNE ts_a1
        LDA #32
        STA room
        BSR ts_scena
ts_a2:                          ; scena 2, poi si aspetta il fuoco
        BSR ts_passo
        BCC ts_a2
ts_via:
        CLR vs_en
        JSR snd_stop
        LDA #SFX_START
        JSR sfx_play
        LDX #25
        JSR snd_wait
        RTS

ts_scena:
        CLR forza
        CLR immune
        JSR load_room
        JSR draw_room
        JSR sc_prepara
        JSR ent_load
        CLR ents+E_FLG          ; niente cavaliere
        JSR calc_tutti
        JMP aggiorna

ts_passo:                       ; C = 1 se premuto il fuoco
        TST vs_bad
        BNE ts_vecchio
        LDX #VS_TMO             ; sincronizzato sul quadro: l'animazione avanza di tanti tick
ts_w:                           ; quanti quadri sono passati (la musica e' gia' avanzata in snd_poll)
        JSR snd_poll
        TST vs_frm
        BNE ts_g
        LEAX -1,X
        BNE ts_w
        CLR vs_en               ; nessun segnale di quadro: ritardo software
        LDA #1
        STA vs_bad
        BRA ts_vecchio
ts_g:
        LDA vs_frm
        CMPA #4
        BLS ts_g2
        LDA #4
ts_g2:
        CLR vs_frm
ts_s1:
        PSHS A
        JSR ent_update
        PULS A
        DECA
        BNE ts_s1
        BRA ts_calc
ts_vecchio:
        LDA #TITOLO_VEL
ts_sub:
        PSHS A
        JSR snd_tick
        JSR ent_update
        TST ts_mov
        BNE ts_nd
        LDY #TICK_DLY           ; scena ferma: un quadro
ts_dl:
        LEAY -1,Y
        BNE ts_dl
ts_nd:
        PULS A
        DECA
        BNE ts_sub
ts_calc:
        JSR calc_tutti
        JSR aggiorna
        LDA n_rett
        STA ts_mov
        JSR read_input
        LDA inp
        BITA #IN_FIRE
        BEQ ts_ril
        TST ts_ok
        BEQ ts_no
        ORCC #$01
        RTS
ts_ril:
        LDA #1
        STA ts_ok
ts_no:
        ANDCC #$FE
        RTS



; --- messaggi a tutto schermo (come l'originale: stanza 31 vuota + testo, si prosegue col fuoco)
mostra_msg:                     ; A = indice del messaggio
        PSHS A
        LDA room
        PSHS A
        LDA #31
        STA room
        JSR load_room
        LDA #BANCO_DATI
        STA bank_cur
        STA BANCO_REG
        LDX #msg_dati
        LDB 1,S
mm_sk:
        TSTB
        BEQ mm_rec
mm_s2:
        LDA ,X+
        CMPA #$FF
        BNE mm_s2
        DECB
        BRA mm_sk
mm_rec:
        LDA ,X+
        LDB #40
        MUL
        ADDB ,X+
        ADCA #0
        ADDD #screen_buf
        TFR D,Y
mm_ch:
        LDA ,X+
        CMPA #$FE
        BEQ mm_rec
        CMPA #$FF
        BEQ mm_fine
        CMPA #$20
        BNE mm_nz
        CLRA
mm_nz:
        STA ,Y+
        BRA mm_ch
mm_fine:
        LDA #BANCO_DEF
        STA bank_cur
        STA BANCO_REG
        JSR draw_room
        LDX #25                 ; mezzo secondo: ignora il fuoco ancora premuto
        JSR snd_wait
mm_w1:
        BSR mm_fuoco
        BEQ mm_w1
mm_w2:
        BSR mm_fuoco
        BNE mm_w2
        PULS A
        STA room
        PULS A
        RTS
mm_fuoco:                       ; Z = 1 se il fuoco non e' premuto
        LDX #1
        JSR snd_wait
        JSR read_input
        LDA inp
        ANDA #IN_FIRE
        RTS

og_msg:                         ; lampada, cola, TV, telefono -> messaggio
        FCB 0,2,1,3

; ---- dati
tab_sfx:                        ; divisore, passo, durata, rumore, scorrimento volume
        FDB 373                 ; SALTO  <- $836D: triangolo che sale, decade in ~300 ms
        FCB 250,16,0,0
        FDB 74                  ; SPADA  <- $83AD: soffio di rumore
        FCB 0,6,1,3
        FDB 37                  ; COLPO  <- $8417: crepitio di rumore acuto
        FCB 0,2,1,3
        FDB 33                  ; OGG    <- $846E: rumore scintillante che scende
        FCB 2,40,1,1
        FDB 745                 ; MORTE  <- $8434: rombo di rumore, decade in 750 ms
        FCB 0,38,1,1
        FDB 300                 ; GODON  (nuovo)
        FCB 216,6,0,1
        FDB 150                 ; GODOFF (nuovo)
        FCB 40,6,0,1
        FDB 600                 ; START  (nuovo)
        FCB 236,20,0,1

; ============================================================================
; SCALE (stanze 22 e 24): traduzione della routine $A3D4 e dei rami "scala" del
; movimento originale (5DA1, 5DBD, 5DD2, 5DEF, 5E32, 5E54).
;   st_on  = bit 1 del flag del giocatore: zona scale attiva
;   st_a   = bit 6 di +$1A: nella zona (niente salto)
;   st_b   = bit 7 di +$1A: sulla scala (niente gravita', diagonale a passi di 4 px)
; ============================================================================
st_zona:                        ; ogni tick, prima del movimento
        LDA room
        CMPA #22
        BEQ sz_si
        CMPA #24
        BEQ sz_si
        CLR st_a
        CLR st_b
        RTS
sz_si:
        TST vx
        BPL sz_arm
        LDA cx                  ; colonna
        CMPA #34
        BLO sz_riga
        TST st_arm
        BEQ sz_riga
        LDA st_on               ; a sinistra oltre la colonna 34: inverte la zona
        EORA #1
        STA st_on
        CLR st_arm
        BRA sz_riga
sz_arm:
        LDA #1
        STA st_arm
sz_riga:
        LDA cy
        CMPA #9
        BHS sz_fl
        CLRB                    ; piano alto: zona attiva da colonna 6 in poi
        LDA cx
        CMPA #6
        BLO sz_st
        INCB
sz_st:
        STB st_on
sz_fl:
        TST st_on
        BNE sz_on
        CLR st_a
        RTS
sz_on:
        LDA #1
        STA st_a
        LDB #29                 ; limite alto della scala: 29 (destra) o 30 (sinistra)
        TST vx
        BPL sz_c1
        LDB #30
sz_c1:
        LDA #16                 ; limite basso: 16 nella stanza 22, 18 nella 24
        STA tt
        LDA room
        CMPA #22
        BEQ sz_c2
        LDA #18
        STA tt
sz_c2:
        LDA cx
        CMPA tt
        BLO sz_no
        PSHS B
        CMPA ,S+
        BHS sz_no
        LDA #1
        STA st_b
        RTS
sz_no:
        CLR st_b
        RTS

do_stairs:                      ; sulla scala: sinistra = su-sinistra, destra = giu-destra
        LDA inp
        BITA #IN_LEFT
        BEQ dsc_r
        LDA #2
        STA an_dly
        CLR an_first
        LDA #5
        STA an_last
        JSR anim
        BCC dsc_rts
        LDA #$81
        STA vx
        STA vy
        JMP apply_v
dsc_r:
        BITA #IN_RIGHT
        BEQ dsc_f
        LDA #2
        STA an_dly
        LDA #14
        STA an_first
        LDA #19
        STA an_last
        JSR anim
        BCC dsc_rts
        LDA #$7F
        STA vx
        STA vy
        JMP apply_v
dsc_f:
        BITA #IN_FIRE
        BEQ dsc_rts
        LDA #1
        STA atk
        JMP attacco
dsc_rts:
        RTS


        IFNE SND_DAC
; ============================================================================
; EFFETTI SUL DAC (SND_DAC=1): segnali brevi e compatti, generati dalla CPU con IRQ mascherati
; (il gioco si ferma per la durata dell'effetto, 15-250 ms). Nessuna musica.
; Riga di tab_dfx (7 byte): tipo (0 = onda quadra, 1 = rumore), semiperiodo iniziale (ritardo in cicli
; di 8), passo (con segno, aggiunto a ogni semiperiodo: positivo = piu' grave), numero di semiperiodi,
; ampiezza (0..63), calo di ampiezza per semiperiodo. I valori sono da tarare all'orecchio.
; ============================================================================
fx_t        EQU $2E80
fx_p        EQU $2E81       ; 2 byte
fx_s        EQU $2E83
fx_n        EQU $2E84
fx_a        EQU $2E85
fx_d        EQU $2E86
fx_v        EQU $2E87
fx_lfs      EQU $2E88       ; 2 byte

dac_fx:                         ; A = numero effetto (SFX_*); conserva i registri
        PSHS CC,D,X,Y,U
        ORCC #$50
        LDB #7
        MUL
        ADDD #tab_dfx
        TFR D,X
        LDA ,X
        STA fx_t
        LDD 1,X
        STD fx_p
        LDA 3,X
        STA fx_s
        LDA 4,X
        STA fx_n
        LDA 5,X
        STA fx_a
        LDA 6,X
        STA fx_d
        LDD #$8000
        STD fx_lfs
        CLR fx_v
fx_l:
        TST fx_t
        BNE fx_ns
        LDA fx_v                ; onda quadra: il livello si alterna
        EORA #1
        STA fx_v
        BRA fx_o
fx_ns:                          ; rumore: LFSR a 16 bit (prese 0 e 3), livello = bit 0
        LDA fx_lfs+1
        TFR A,B
        LSRB
        LSRB
        LSRB
        EORB fx_lfs+1
        LSRB                    ; riporto = bit 0 xor bit 3
        ROR fx_lfs
        ROR fx_lfs+1
        LDA fx_lfs+1
        ANDA #1
fx_o:
        BEQ fx_z
        LDA fx_a
fx_z:
        STA DAC
        LDX fx_p                ; ritardo del semiperiodo
fx_w:
        LEAX -1,X
        BNE fx_w
        LDB fx_s                ; il semiperiodo cambia del passo (minimo 16)
        SEX
        ADDD fx_p
        BMI fx_min
        CMPD #16
        BHS fx_ok
fx_min:
        LDD #16
fx_ok:
        STD fx_p
        LDA fx_a                ; l'ampiezza cala
        SUBA fx_d
        BHS fx_ad
        CLRA
fx_ad:
        STA fx_a
        DEC fx_n
        BNE fx_l
        CLR DAC
        PULS CC,D,X,Y,U,PC

tab_dfx:                        ; stesso ordine di SFX_*: SALTO, SPADA, COLPO, OGG, MORTE, GODON, GODOFF, START, ATTERRA
        FCB 0                   ; SALTO: breve glissando in salita
        FDB 120
        FCB -3,24,25,0
        FCB 1                   ; SPADA: fruscio
        FDB 12
        FCB 1,120,24,0
        FCB 1                   ; COLPO (collisione): scoppio di rumore che cala
        FDB 80
        FCB 3,45,45,1
        FCB 0                   ; OGG: trillo in salita
        FDB 200
        FCB -6,40,35,0
        FCB 0                   ; MORTE: discesa
        FDB 150
        FCB 12,60,55,1
        FCB 0                   ; GODON
        FDB 100
        FCB 0,30,30,0
        FCB 0                   ; GODOFF
        FDB 160
        FCB 0,30,30,0
        FCB 0                   ; START
        FDB 150
        FCB -2,60,35,0
        FCB 0                   ; ATTERRA: tonfo grave
        FDB 500
        FCB 25,14,50,3
        ENDC

; ============================================================================
; DATI (generati da estrai.py). Tutto resta sotto $A000.
; ============================================================================
        INCLUDE "dati_mosse.inc"
        INCLUDE "dati_fiamma.inc"
        INCLUDE "dati_stanze.inc"
        INCLUDE "dati_colori.inc"
        INCLUDE "dati_entita.inc"
        INCLUDE "dati_sprite.inc"

mtab_r:                        ; tabella specchiata, riempita all'avvio da mtr_init
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0
        FCB 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0

fine_programma:

        END start
