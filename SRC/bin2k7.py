#!/usr/bin/env python3
"""bin2k7.py - incapsula un .bin (lwasm --format=decb) in un .k7 Thomson MO/PC128.

Uso:  python3 bin2k7.py input.bin output.k7 [NOME] [--append]

Formato blocco (come da k7mofs.c, OlivierP, basato sul post DCMOTO):
  16 x 01, 3C 5A, tipo, lunghezza, dati, checksum
  - lunghezza = 1 (lunghezza) + dati + 1 (checksum); 0x00 significa 256
  - checksum  = (-sum(dati)) & 0xFF  (somma dati + checksum == 0 mod 256)
  - tipo 00 = intestazione (14 byte: nome[8] ext[3] tipo file, modo, modo)
  - tipo 01 = dati (max 254 byte per blocco)
  - tipo FF = fine file (lunghezza 02, checksum 00)
"""
import sys
import struct

SYNC = bytes([0x01] * 16) + b"\x3c\x5a"
MAX_DATA = 254


def checksum(data: bytes) -> int:
    return (-sum(data)) & 0xFF


def block(btype: int, data: bytes) -> bytes:
    assert len(data) <= MAX_DATA
    return SYNC + bytes([btype, (len(data) + 2) & 0xFF]) + data + bytes([checksum(data)])


def check_decb(payload: bytes) -> None:
    """Controlla che il payload sia un DECB ben formato e ne stampa i segmenti."""
    i, n = 0, len(payload)
    while True:
        if i >= n:
            raise ValueError("DECB: manca il blocco finale FF")
        t = payload[i]
        if t == 0x00:
            if i + 5 > n:
                raise ValueError("DECB: blocco troncato")
            length, addr = struct.unpack(">HH", payload[i + 1:i + 5])
            if i + 5 + length > n:
                raise ValueError("DECB: dati troncati")
            print(f"  segmento ${addr:04X}-${addr + length - 1:04X} ({length} byte)")
            i += 5 + length
        elif t == 0xFF:
            if i + 5 != n:
                raise ValueError("DECB: byte extra dopo il blocco finale")
            exec_addr = struct.unpack(">H", payload[i + 3:i + 5])[0]
            print(f"  exec ${exec_addr:04X}")
            return
        else:
            raise ValueError(f"DECB: tipo blocco inatteso {t:02X} a offset {i}")


def build_k7(payload: bytes, name: str, ext: str = "BIN") -> bytes:
    name = name.upper().ljust(8)[:8].encode("ascii")
    ext = ext.upper().ljust(3)[:3].encode("ascii")
    header = name + ext + bytes([0x02, 0x00, 0x00])  # 02 = binario
    out = bytearray(block(0x00, header))
    for off in range(0, len(payload), MAX_DATA):
        out += block(0x01, payload[off:off + MAX_DATA])
    out += block(0xFF, b"")
    return bytes(out)


def verify_k7(k7: bytes, payload: bytes) -> None:
    """Rilegge il .k7 prodotto: sync, checksum, e payload ricostruito == input."""
    i, got, ended = 0, bytearray(), False
    while i < len(k7):
        if k7[i:i + 18] != SYNC:
            raise ValueError(f"sync mancante a offset {i}")
        t, ln = k7[i + 18], k7[i + 19]
        ln = ln or 256
        data = k7[i + 20:i + 18 + ln]
        chk = k7[i + 18 + ln]
        if (sum(data) + chk) & 0xFF:
            raise ValueError(f"checksum errato a offset {i}")
        if t == 0x01:
            got += data
        elif t == 0xFF:
            ended = True
        i += 18 + ln + 1
    if not ended or bytes(got) != payload:
        raise ValueError("payload ricostruito diverso dall'input")


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    append = "--append" in sys.argv
    if len(args) < 2:
        sys.exit(__doc__)
    src, dst = args[0], args[1]
    name = args[2] if len(args) > 2 else dst.rsplit("/", 1)[-1].split(".")[0]
    payload = open(src, "rb").read()
    print(f"{src}: {len(payload)} byte")
    check_decb(payload)
    k7 = build_k7(payload, name)
    verify_k7(k7, payload)
    with open(dst, "ab" if append else "wb") as f:
        f.write(k7)
    print(f"{dst}: scritto '{name.upper()[:8]}.BIN' ({len(k7)} byte)")


if __name__ == "__main__":
    main()
