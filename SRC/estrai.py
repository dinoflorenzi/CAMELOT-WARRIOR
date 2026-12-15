#!/usr/bin/env python3
"""Estrae dal .prg C64 di Camelot Warriors i file .inc per camelot_v5.asm.

Uso:  python estrai.py "Camelot Warriors (1986)(Ariolasoft).prg"
Richiede: py65 (pip install py65), Pillow solo per l'anteprima opzionale (--anteprima).
"""
import sys
from py65.devices.mpu6502 import MPU


def decomprimi(path):
    """Esegue i due decompressori del gioco in un 6502 emulato e ritorna i 64K di RAM."""
    d = open(path, 'rb').read()
    m = MPU(); mem = m.memory
    load = d[0] | d[1] << 8
    mem[load:load + len(d) - 2] = list(d[2:])
    mem[1] = 0x37
    end = load + len(d) - 2
    mem[0x2d], mem[0x2e] = end & 255, end >> 8
    for stadio, limite in ((1, 0x400), (2, 0x200)):
        m.pc = 0x810; mem[1] = 0x37; dentro = False
        for _ in range(60_000_000):
            if 0x100 <= m.pc < limite:
                dentro = True
            elif dentro and (stadio == 2 or m.pc >= 0x400):
                break
            if m.pc >= 0xe000 and mem[1] & 2:      # chiamata alla ROM: ritorna subito
                m.pc = (m.stPopWord() + 1) & 0xffff
                continue
            m.step()
        else:
            sys.exit(f'decompressione stadio {stadio} non terminata')
    return bytes(x & 255 for x in mem[0:65536])


d = decomprimi(sys.argv[1])
w = lambda a: d[a] | d[a + 1] << 8


def fcb(f, dati, n=16):
    for i in range(0, len(dati), n):
        f.write('        FCB ' + ','.join(f'${b:02X}' for b in dati[i:i + n]) + '\n')


# --- stanze ---------------------------------------------------------------
blocchi = {}
with open('dati_stanze.inc', 'w') as f:
    f.write('; generato da estrai.py - non modificare\nroom_tbl:\n')
    for n in range(1, 32):
        f.write(f'        FDB stanza{n:02d}\n')
    f.write('        FDB stanza31            ; stanza 32: seconda scena del titolo, stesso fondale\n')
    for n in range(1, 32):
        p = (w(0x7bea + 2 * n) + 0x6719) & 0xffff
        logica = 0x9ba6 if n == 31 else w(0x96da + 2 * n)
        f.write(f'stanza{n:02d}:\n        FCB {",".join(str(x) for x in d[logica:logica+4])}   ; su,dx,giu,sx\n')
        f.write(f'        FCB {d[p]}\n')
        for i in range(d[p]):
            col, riga = d[p + 1 + 4 * i], d[p + 2 + 4 * i]
            ptr = (w(p + 3 + 4 * i) + 0x85eb) & 0xffff
            blocchi[ptr] = f'blk_{ptr:04X}'
            f.write(f'        FDB {riga * 40 + col},blk_{ptr:04X}\n')
    for ptr in sorted(blocchi):
        larg, alt = d[ptr], d[ptr + 1]
        f.write(f'blk_{ptr:04X}:\n')
        fcb(f, d[ptr:ptr + 2 + larg * alt])

# --- charset e colori ------------------------------------------------------
with open('dati_charset.inc', 'w') as f:
    f.write('; generato da estrai.py\ncharset_a:\n'); fcb(f, d[0xad5f:0xb55f], 8)
    f.write('charset_b:\n'); fcb(f, d[0xb55f:0xbd5f], 8)

# colore C64 -> indice palette Thomson standard (stessa corrispondenza del tuo sorgente)
C2T = [0, 7, 1, 6, 5, 2, 4, 3, 15, 15, 9, 8, 8, 10, 12, 11]
with open('dati_colori.inc', 'w') as f:
    f.write('; generato da estrai.py - byte colore pronto: inchiostro nel nibble alto\n')
    a = [d[0x8a3b + i] & 15 for i in range(256)]
    lago = list(a)
    for i in range(0x80, 0xbf):           # stanze 13-18: il marrone diventa blu ($A24A)
        if lago[i] == 9:
            lago[i] = 6
    b = [d[0x8b3b + i] & 15 for i in range(256)]
    for nome, tab in (('col_a', a), ('col_lago', lago), ('col_b', b)):
        f.write(f'{nome}:\n'); fcb(f, [C2T[x] << 4 for x in tab])

# --- mosse del giocatore ---------------------------------------------------
with open('dati_mosse.inc', 'w') as f:
    f.write('; generato da estrai.py - tabella $95B3 originale\nmosse:\n')
    fcb(f, d[0x95b3:0x95b3 + 0x4c], 5)

# --- grafica degli sprite ---------------------------------------------------
# I blocchi restano nel formato C64 (21 righe x 3 byte, 2 bit per pixel): il motore li
# espande con quattro tabelle (maschera e forma, dritte e specchiate).
SPLIT = {25: 23, 27: 26}
SPLIT_INV = {25: 23, 27: 26}
TIPI = sorted({0, 1, 15, 20, 21, 24, 25, 27} | {d[w(0x96da + 2 * n) + 5 + 9 * i] for n in range(1, 31)
                          for i in range(d[w(0x96da + 2 * n) + 4])})
LISTE = sorted(w(0x8c3b + 2 * t) for t in range(29)) + [0x8e75]
grafiche, fotogrammi, tabella = {}, {}, {}


def pixel_blocco(g):
    out = []
    for y in range(21):
        b = d[g + 3 * y:g + 3 * y + 3]
        v = b[0] << 16 | b[1] << 8 | b[2]
        out.append([(v >> (22 - 2 * i)) & 3 for i in range(12) for _ in (0, 1)])
    return out


for t in TIPI:
    lista = w(0x8c3b + 2 * t)
    n_stati = (min(x for x in LISTE if x > lista) - lista) // 4
    for s in range(n_stati):
        desc, graf = w(lista + 4 * s), w(lista + 4 * s + 2)
        specchio, graf = graf >> 15, graf & 0x7fff
        parti = []
        for k in range(d[desc]):
            _, dy, dx = d[desc + 3 + 3 * k:desc + 6 + 3 * k]
            dx = -(dx & 127) if dx & 128 else dx
            dy = -(dy & 127) if dy & 128 else dy
            g = graf + 64 * k
            grafiche[g] = pixel_blocco(g)
            spada = 1 if t == 0 and k == 2 else 0
            parti.append((dx, dy, specchio, spada, g))
        divisi = {t: parti} if t not in SPLIT else {t: parti[:2], SPLIT[t]: parti[2:]}
        for tt, pp in divisi.items():
            chiave = tuple(pp)
            if chiave not in fotogrammi:
                fotogrammi[chiave] = f'fot_{len(fotogrammi):03d}'
            tabella.setdefault(tt, []).append(fotogrammi[chiave])

def raddoppia(b, quali):
    out = 0
    for i in range(4):
        if (b >> (6 - 2 * i)) & 3 >= quali:
            out |= 0xc0 >> (2 * i)
    return out


rev = lambda v: int(f'{v:08b}'[::-1], 2)
with open('dati_sprite.inc', 'w') as f:
    f_main = f
    f.write('; generato da estrai.py\n')
    for nome, tab in (('mtab', [raddoppia(i, 1) for i in range(256)]), ('ftab', [raddoppia(i, 2) for i in range(256)])):
        if nome == 'ftab':
            continue            # forma = mtab[byte AND $AA]
        f.write(f'{nome}:\n'); fcb(f, tab)
    f.write('tipo_tbl:\n')
    for t in range(29):
        f.write(f'        FDB {"tipo%02d" % t if t in tabella else 0}\n')
    for t, stati in tabella.items():
        f.write(f'tipo{t:02d}:\n')
        for nome in stati:
            f.write(f'        FDB {nome}\n')
    for parti, nome in fotogrammi.items():
        x0 = min(p[0] for p in parti); y0 = min(p[1] for p in parti)
        x1 = max(p[0] for p in parti) + 24; y1 = max(p[1] for p in parti) + 21
        f.write(f'{nome}:\n        FCB ${x0 & 255:02X},${y0 & 255:02X},{x1 - x0},{y1 - y0},{len(parti)}\n')
        for dx, dy, sp, spada, g in parti:
            f.write(f'        FCB ${dx & 255:02X},${dy & 255:02X},{sp + 2 * spada}\n        FDB gfx_{g:04X}\n')
    # i blocchi grafici sono quasi tutti righe vuote: si dispongono in modo che i byte a zero
    # prima e dopo si condividano tra blocchi vicini (la routine legge sempre 63 byte)
    info = {}
    for g in sorted(grafiche):
        riga = [any(d[g + 3 * y:g + 3 * y + 3]) for y in range(21)]
        a_ = riga.index(True) if True in riga else 0
        b_ = 20 - riga[::-1].index(True) if True in riga else a_
        info[g] = (a_, b_)
    rest = sorted(info, key=lambda g: info[g][0])
    ordine = [rest.pop(0)]
    while rest:
        u = info[ordine[-1]]
        m = min(rest, key=lambda g: max(20 - u[1], info[g][0]))
        rest.remove(m); ordine.append(m)
    buf, pos = bytearray(), {}
    for g in ordine:
        a_, b_ = info[g]
        pre, post = 3 * a_, 3 * (20 - b_)
        z = 0
        while z < len(buf) and buf[-1 - z] == 0:
            z += 1
        buf += bytes(max(0, pre - z))
        pos[g] = len(buf) - pre
        buf += d[g + 3 * a_:g + 3 * (b_ + 1)] + bytes(post)
        assert bytes(buf[pos[g]:pos[g] + 63]) == d[g:g + 63], hex(g)
    f.write('gfx_pool:\n')
    fcb(f, list(buf), 16)
    for g in ordine:
        f.write(f'gfx_{g:04X} EQU gfx_pool+{pos[g]}\n')
    print('grafica sprite', len(buf), 'byte invece di', 63 * len(info))

# --- entita' e script ------------------------------------------------------
script, max_ent = {}, 0


def converti_script(a):
    """Intestazione (5 byte) + passi; le posizioni di $FE diventano big-endian."""
    out = list(d[a:a + 5]); p = a + 5
    while True:
        c = d[p]
        if c in (0x00, 0xff):
            return out + [c]
        if c == 0xfe:
            _, attesa, xl, xc, yl, yr = d[p:p + 6]
            out += [0xfe, attesa, xc, xl, yr, yl]; p += 6
        elif c == 0xfd:
            out.append(c); p += 1
        else:
            out += list(d[p:p + 3]); p += 3


with open('dati_entita.inc', 'w') as f:
    f.write('; generato da estrai.py\n; per entita\': tipo, stato, colore, x(2), y(2), script(2)\nent_tbl:\n')
    for n in range(1, 33):
        f.write(f'        FDB ent{n:02d}\n')
    for n in range(1, 33):
        p = {31: 0x9ba6, 32: 0x9b2c}.get(n, None)
        p = (p if p else w(0x96da + 2 * n)) + 4
        recs = [d[p + 1 + 9 * i:p + 10 + 9 * i] for i in range(d[p])]
        recs = [r for r in recs if r[0] != 0]
        if n == 31:
            recs = recs[:5]                 # solo il gruppo di destra (7 posti nemico)
        if n == 32:                         # striscioni larghi: seconda meta' = tipo 23 / 26
            recs += [bytes([SPLIT_INV[r[0]]]) + bytes(r[1:]) for r in recs if r[0] in SPLIT_INV]
        max_ent = max(max_ent, len(recs))
        f.write(f'ent{n:02d}:\n        FCB {len(recs)}\n')
        for r in recs:
            a = r[7] | r[8] << 8
            script[a] = converti_script(a)
            f.write(f'        FCB {r[0]},{r[1]},${C2T[r[2] & 15] << 4:02X},${r[4]:02X},${r[3]:02X},${r[6]:02X},${r[5]:02X}\n')
            f.write(f'        FDB scr_{a:04X}\n')
    # entita' create durante il gioco: incantesimo del druido e palla del mostro
    for nome, a in (('sp_druido', 0x975a), ('sp_mostro', 0x976c)):
        r = d[a:a + 9]
        s_a = r[7] | r[8] << 8
        script[s_a] = converti_script(s_a)
        f.write(f'{nome}:\n        FCB {r[0]},{r[1]},${C2T[r[2] & 15] << 4:02X},${r[4]:02X},${r[3]:02X},${r[6]:02X},${r[5]:02X}\n')
        f.write(f'        FDB scr_{s_a:04X}\n')
    # posizione del cavaliere nelle stanze di arrivo dei livelli
    for n in (7, 19):
        p = w(0x96da + 2 * n) + 4
        r = next(r for r in (d[p + 1 + 9 * i:p + 10 + 9 * i] for i in range(d[p])) if r[0] == 0)
        f.write(f'inizio{n:02d}:\n        FCB ${r[4]:02X},${r[3]:02X},${r[6]:02X},${r[5]:02X}\n')
    # righe che scorrono (riga 0 sempre; riga r = tabella[25 - r])
    stanze_sc = list(d[0x9613:0x9618])
    f.write('sc_stanze:\n'); fcb(f, stanze_sc)
    f.write('sc_righe:\n')
    for i in range(len(stanze_sc)):
        t = w(0x9619 + 2 * i)
        fcb(f, [1] + [d[t + 25 - r] for r in range(1, 25)], 25)
    for a, dati in sorted(script.items()):
        f.write(f'scr_{a:04X}:\n')
        fcb(f, dati)

if '--anteprima' in sys.argv:
    from PIL import Image
    colori = {0: 3}
    for n in range(1, 31):
        p = w(0x96da + 2 * n) + 4
        for i in range(d[p]):
            colori.setdefault(d[p + 1 + 9 * i], d[p + 3 + 9 * i] & 15)
    C = [(0,0,0),(255,255,255),(255,0,0),(0,255,255),(255,0,255),(0,200,0),(0,0,255),(255,255,0)]
    S = Image.new('RGB', (28 * 50, len(tabella) * 66), (45, 45, 45))
    per_nome = {v: k for k, v in fotogrammi.items()}
    for r, (t, stati) in enumerate(tabella.items()):
        for s, nome in enumerate(stati):
            for dx, dy, sp, spada, g in per_nome[nome]:
                for y, riga in enumerate(grafiche[g]):
                    for x, c in enumerate(riga[::-1] if sp else riga):
                        if c:
                            X, Y = s * 50 + 24 + dx + x, r * 66 + 1 + dy + y
                            if 0 <= X < S.width and 0 <= Y < S.height:
                                col = C2T[colori.get(t, 1)]
                                S.putpixel((X, Y), C[col & 7] if c >= 2 else (0, 0, 0))
    S.resize((S.width * 2, S.height * 2), 0).save('anteprima_sprite.png')

print('creati i file .inc: grafiche', len(grafiche), 'fotogrammi', len(fotogrammi),
      'byte sprite', len(grafiche) * 63 + sum(5 + 5 * len(k) for k in fotogrammi) + 1024 + 58 + 2 * sum(map(len, tabella.values())),
      'script', sum(map(len, script.values())), 'max entita', max_ent)

# --- fiamma animata (stanze 21, 22, 27, 29): due fotogrammi da 16 byte per i caratteri $E0/$E1 (routine originale $6697)
with open('dati_fiamma.inc', 'w') as f:
    f.write('; generato da estrai.py\nfiamma_dati:\n'); fcb(f, d[0x95f3:0x9613], 16)
