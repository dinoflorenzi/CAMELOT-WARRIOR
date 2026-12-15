#!/usr/bin/env python3
"""Riscrive i file di un .fd Thomson che ha 256 byte per settore nel formato
del DOS Thomson (255 byte utili per settore).  Uso: fd255.py in.fd out.fd
Va applicato UNA volta sola, a un disco appena creato col formato errato."""
import sys

FAT = (20 * 16 + 1) * 256          # pista 20, settore 2
DIR = (20 * 16 + 2) * 256          # pista 20, settori 3-16


def catena(d, b):
    out = []
    while True:
        n = d[FAT + 1 + b]
        if 0xC1 <= n <= 0xC8:
            return out + [(b, n - 0xC0)]
        if n >= 0xC0 or b in [x for x, _ in out]:
            sys.exit("FAT non valida")
        out.append((b, 8))
        b = n


def bin_ok(f):
    """True se f e' un .bin DECB completo (segmenti 00 e coda FF)."""
    i = 0
    while i + 5 <= len(f):
        n = int.from_bytes(f[i + 1:i + 3], "big")
        if f[i] == 0xFF:
            return n == 0
        if f[i] != 0:
            return False
        i += 5 + n
    return False


def main(src, dst):
    d = bytearray(open(src, "rb").read())
    for e in range(DIR, DIR + 14 * 256, 32):
        if d[e] in (0x00, 0xFF):
            continue
        nome = d[e:e + 11].decode("latin1")
        blocchi = catena(d, d[e + 13])
        ultimo = int.from_bytes(d[e + 14:e + 16], "big")
        f = bytearray()
        for b, ns in blocchi:
            f += d[b * 2048:b * 2048 + ns * 256]
        f = bytes(f[:len(f) - 256 + ultimo])
        if d[e + 11] == 2 and not bin_ok(f):
            sys.exit(nome + ": non e' un .bin integro a 256 byte/settore, non tocco nulla")
        ns = max(1, (len(f) + 254) // 255)          # settori necessari
        nb = (ns + 7) // 8                          # blocchi necessari
        lista = [b for b, _ in blocchi]
        while len(lista) < nb:
            libero = next((b for b in range(160) if d[FAT + 1 + b] == 0xFF), None)
            if libero is None:
                sys.exit("disco pieno")
            d[FAT + 1 + libero] = 0xC8              # prenotato
            lista.append(libero)
        for b in lista[nb:]:
            d[FAT + 1 + b] = 0xFF
        lista = lista[:nb]
        for k, b in enumerate(lista):
            d[FAT + 1 + b] = lista[k + 1] if k + 1 < nb else 0xC0 + ns - 8 * (nb - 1)
        for s in range(ns):
            o = lista[s // 8] * 2048 + (s % 8) * 256
            d[o:o + 256] = f[s * 255:s * 255 + 255].ljust(256, b"\0")
        d[e + 14:e + 16] = (len(f) - 255 * (ns - 1)).to_bytes(2, "big")
        print("%s %d byte, %d settori" % (nome, len(f), ns))
    open(dst, "wb").write(d)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
