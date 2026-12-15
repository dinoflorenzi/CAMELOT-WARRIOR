#!/usr/bin/env python3
"""mkfd.py - gestione immagini .fd Thomson (DOS BASIC, 3.5" una faccia, 327680 byte).

Layout verificato su un disco reale:
  settore 256 B, 16 sett/traccia, 80 tracce; offset = (t*16 + s-1)*256
  blocco = 8 settori (mezza traccia), 160 blocchi; blocchi 40,41 (traccia 20) = FE
  FAT   = traccia 20 settore 2: byte0=0, blocco n all'offset 1+n
          FF libero | FE riservato | C1..C8 ultimo blocco (n settori) | altro = blocco successivo
  DIR   = traccia 20 settori 3..16, voci da 32 B:
          nome8 ext3 tipo flag primoblocco ultimo_sett_byte(2) 00 + 7 spazi + 8 zeri
          primo byte FF = voce libera, 00 = cancellata
Uso:  mkfd.py ls|check DISK
      mkfd.py extract DISK NOME.EXT [-o FILE]
      mkfd.py extract-all DISK [-o CARTELLA]      (default: cartella con il nome del disco)
      mkfd.py add-dir DISK CARTELLA [--replace]   (aggiunge tutti i file; tipo dall'estensione)
      mkfd.py add DISK FILE [--name NOME.EXT] [--type N] [--flag N]
      mkfd.py rm DISK NOME.EXT
      mkfd.py new DISK [--template DISK_ESISTENTE]
"""
import argparse, os, sys

SEC, SPT, TRK = 256, 16, 80
DATA = 255   # byte di dati per settore (il 256o e' riempimento 00) - verificato su 5 file reali
NBLK = 160
SYS_TRACK = 20
EXT_TYPE = {"BIN": 2, "MAP": 2, "BAS": 0}


def off(t, s):
    return (t * SPT + s - 1) * SEC


def blk_off(b, i=0):
    t, h = divmod(b, 2)
    return off(t, h * 8 + 1 + i)


class Disk:
    def __init__(self, data):
        if len(data) != SEC * SPT * TRK:
            raise SystemExit(f"dimensione {len(data)} diversa da 327680 (una faccia 80x16x256)")
        self.d = bytearray(data)

    # --- FAT ---
    @property
    def fat_off(self):
        return off(SYS_TRACK, 2)

    def fat(self, b):
        return self.d[self.fat_off + 1 + b]

    def set_fat(self, b, v):
        self.d[self.fat_off + 1 + b] = v

    def chain(self, first):
        out, b, seen = [], first, set()
        while True:
            if b >= NBLK or b in seen:
                raise ValueError(f"catena FAT non valida al blocco {b}")
            seen.add(b)
            v = self.fat(b)
            if 0xC1 <= v <= 0xC8:
                out.append((b, v - 0xC0))
                return out
            out.append((b, 8))
            b = v

    # --- directory ---
    def entries(self):
        for s in range(3, 17):
            for o in range(0, SEC, 32):
                yield off(SYS_TRACK, s) + o

    def read_entries(self):
        res = []
        for p in self.entries():
            e = self.d[p:p + 32]
            if e[0] in (0x00, 0xFF):
                continue
            name = e[:8].decode("latin1").rstrip() + "." + e[8:11].decode("latin1").rstrip()
            res.append(dict(pos=p, name=name, type=e[11], flag=e[12], first=e[13],
                            last=(e[14] << 8) | e[15]))
        return res

    def find(self, name):
        for e in self.read_entries():
            if e["name"] == name:
                return e
        return None

    def read_file(self, e):
        ch = self.chain(e["first"])
        data = bytearray()
        nsec = 0
        for b, n in ch:
            for i in range(n):   # ogni settore: 255 byte di dati + 1 byte di riempimento (00)
                o = blk_off(b, i)
                data += self.d[o:o + DATA]
            nsec += n
        size = (nsec - 1) * DATA + e["last"]   # ultimo settore pieno => settore extra con last=0
        return bytes(data[:size]), ch

    def free_blocks(self):
        return [b for b in range(NBLK) if self.fat(b) == 0xFF]

    def delete(self, name):
        e = self.find(name)
        if not e:
            raise SystemExit(f"{name} non trovato")
        for b, _ in self.chain(e["first"]):
            self.set_fat(b, 0xFF)
        self.d[e["pos"]] = 0x00
        return e

    def add(self, name, data, ftype, flag):
        base, _, ext = name.partition(".")
        if not (1 <= len(base) <= 8 and len(ext) <= 3):
            raise SystemExit("nome non valido (formato 8.3)")
        old = self.find(name)
        slot = None
        if old:  # sostituzione: stessa voce di directory
            slot = old["pos"]
            for b, _ in self.chain(old["first"]):
                self.set_fat(b, 0xFF)
        else:
            for p in self.entries():
                if self.d[p] in (0x00, 0xFF):
                    slot = p
                    break
        if slot is None:
            raise SystemExit("directory piena")
        nsec = len(data) // DATA + 1   # settore extra se la lunghezza e' multipla di 255 (last=0)
        nblk = -(-nsec // 8)
        free = self.free_blocks()
        if len(free) < nblk:
            raise SystemExit(f"spazio insufficiente: servono {nblk} blocchi, liberi {len(free)}")
        blocks = free[:nblk]
        padded = data + bytes(nsec * DATA - len(data))
        left = nsec
        for i, b in enumerate(blocks):
            n = min(8, left)
            chunk = b"".join(padded[(i * 8 + k) * DATA:(i * 8 + k + 1) * DATA] + b"\x00" for k in range(n))
            self.d[blk_off(b):blk_off(b) + 8 * SEC] = chunk + bytes([0xE5]) * (8 * SEC - len(chunk))
            self.set_fat(b, 0xC0 + n if i == len(blocks) - 1 else blocks[i + 1])
            left -= n
        last = len(data) % DATA
        e = bytearray(32)
        e[:8] = base.ljust(8).encode("latin1")
        e[8:11] = ext.ljust(3).encode("latin1")
        e[11], e[12], e[13] = ftype, flag, blocks[0]
        e[14], e[15] = last >> 8, last & 255
        e[16] = 0x00
        e[17:24] = b" " * 7
        self.d[slot:slot + 32] = e

    def check(self):
        errs = []
        used = {}
        for e in self.read_entries():
            try:
                ch = self.chain(e["first"])
            except ValueError as x:
                errs.append(f"{e['name']}: {x}")
                continue
            for b, _ in ch:
                if b in used:
                    errs.append(f"blocco {b} condiviso da {used[b]} e {e['name']}")
                used[b] = e["name"]
        for b in (SYS_TRACK * 2, SYS_TRACK * 2 + 1):
            if self.fat(b) != 0xFE:
                errs.append(f"blocco {b} (traccia 20) non riservato")
        return errs

    @staticmethod
    def blank(template=None):
        d = bytearray([0xE5]) * (SEC * SPT * TRK)
        t = off(SYS_TRACK, 1)
        d[t:t + SEC] = (template.d[t:t + SEC] if template else (b" " * 8).ljust(SEC, b"\0"))
        fat = bytearray(SEC)
        for b in range(NBLK):
            fat[1 + b] = 0xFF
        fat[1 + 40] = fat[1 + 41] = 0xFE
        d[off(SYS_TRACK, 2):off(SYS_TRACK, 2) + SEC] = fat
        for s in range(3, 17):
            d[off(SYS_TRACK, s):off(SYS_TRACK, s) + SEC] = b"\xff" * SEC
        return Disk(d)


def load(p):
    return Disk(open(p, "rb").read())


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    for c in ("ls", "check"):
        sub.add_parser(c).add_argument("disk")
    x = sub.add_parser("extract"); x.add_argument("disk"); x.add_argument("name"); x.add_argument("-o")
    a = sub.add_parser("add"); a.add_argument("disk"); a.add_argument("file")
    a.add_argument("--name"); a.add_argument("--type", type=int); a.add_argument("--flag", type=int, default=0)
    xa = sub.add_parser("extract-all"); xa.add_argument("disk"); xa.add_argument("-o")
    ad = sub.add_parser("add-dir"); ad.add_argument("disk"); ad.add_argument("folder")
    ad.add_argument("--replace", action="store_true", help="sostituisce i file gia' presenti con lo stesso nome")
    r = sub.add_parser("rm"); r.add_argument("disk"); r.add_argument("name")
    n = sub.add_parser("new"); n.add_argument("disk"); n.add_argument("--template")
    A = ap.parse_args()

    if A.cmd == "new":
        if os.path.exists(A.disk):
            raise SystemExit("il file esiste già")
        open(A.disk, "wb").write(Disk.blank(load(A.template) if A.template else None).d)
        return
    D = load(A.disk)
    if A.cmd == "ls":
        for e in D.read_entries():
            data, ch = D.read_file(e)
            print(f"{e['name']:13} tipo={e['type']} flag={e['flag']:02X} blocco={e['first']:3d} blocchi={len(ch):2d} byte={len(data)}")
        print(f"liberi: {len(D.free_blocks())} blocchi ({len(D.free_blocks()) * 2} KB)")
    elif A.cmd == "check":
        errs = D.check()
        print("OK" if not errs else "\n".join(errs))
        sys.exit(1 if errs else 0)
    elif A.cmd == "extract":
        e = D.find(A.name.upper())
        if not e:
            raise SystemExit("non trovato")
        open(A.o or A.name, "wb").write(D.read_file(e)[0])
    elif A.cmd == "extract-all":
        out = A.o or os.path.splitext(os.path.basename(A.disk))[0]
        os.makedirs(out, exist_ok=True)
        for e in D.read_entries():
            data = D.read_file(e)[0]
            open(os.path.join(out, e["name"]), "wb").write(data)
            print(f"{e['name']:13} {len(data)} byte")
        print(f"estratti in {out}/")
    elif A.cmd == "add-dir":
        n = 0
        for f in sorted(os.listdir(A.folder)):
            path = os.path.join(A.folder, f)
            if not os.path.isfile(path):
                continue
            name = f.upper()
            base, _, ext = name.rpartition(".")
            if not base or len(base) > 8 or len(ext) > 3 or ext not in EXT_TYPE:
                print(f"saltato {f}: nome 8.3 con estensione BIN/MAP/BAS richiesto")
                continue
            if D.find(name):
                if not A.replace:
                    print(f"saltato {name}: esiste gia' (usa --replace)")
                    continue
                D.delete(name)
            D.add(name, open(path, "rb").read(), EXT_TYPE[ext], 0)
            print(f"aggiunto {name}")
            n += 1
        errs = D.check()
        if errs:
            raise SystemExit("\n".join(errs))
        open(A.disk, "wb").write(D.d)
        print(f"{n} file aggiunti, liberi: {len(D.free_blocks())} blocchi")
    elif A.cmd == "rm":
        D.delete(A.name.upper())
        open(A.disk, "wb").write(D.d)
    elif A.cmd == "add":
        name = (A.name or os.path.basename(A.file)).upper()
        ext = name.rpartition(".")[2]
        t = A.type if A.type is not None else EXT_TYPE.get(ext)
        if t is None:
            raise SystemExit("tipo sconosciuto per questa estensione: usa --type")
        D.add(name, open(A.file, "rb").read(), t, A.flag)
        errs = D.check()
        if errs:
            raise SystemExit("\n".join(errs))
        open(A.disk, "wb").write(D.d)


if __name__ == "__main__":
    main()
