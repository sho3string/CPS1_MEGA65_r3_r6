#!/usr/bin/env python3
"""Build Ghouls'n Ghosts (World, ghouls) ROM files for the MEGA65 CPS1 core.

ROMs are located by CRC32, so MAME-compatible filenames are not required.

Usage:
    python3 tools/build_ghouls_roms.py ghouls.zip [output_folder]

Output (default: arcade/ghouls):
    ghouls_main.rom  1 MB     68000 program, 68000 byte order
    ghouls_gfx.rom   3 MB     CPS1 graphics region layout
    ghouls_snd.rom   96 KB    Z80 program region (0x18000, including gap)
    ghouls_pcm.rom  256 KB    Empty OKI region (Ghouls'n Ghosts has no samples)
    ghouls_cfg.rom   64 B     jtcps1 game header / CPS-B configuration

ROM definitions and CPS1 header configuration:
    HBMAME cps1.cpp (ghouls), JTCORES cores/cps1/cfg/mame2mra.toml.
"""
import hashlib
import sys
import zipfile
import zlib
from pathlib import Path

# Ghouls'n Ghosts (World, set name "ghouls"), HBMAME cps1.cpp.
# Main CPU: four 128 KB byte-wide ROMs, followed by one 512 KB word ROM.
MAIN = [
    (0x00000, 0x166a58a2, 0x7ac8407a),  # c02.p1 / c02.p2
    (0x40000, 0xf734b2be, 0x03d3e714),  # c02.p3 / c02.p4
]
MAIN_WORD = (0x80000, 0x3ea1b0f2)       # c02.p5, ROM_LOAD16_WORD

# Graphics region: 4 x 512 KB ROM_LOAD64_WORD, then 16 x 64 KB ROM_LOAD64_BYTE.
GFX_WORD = [
    (0x000000, 0x0ba9c0b0),             # c02.c01
    (0x000002, 0x5d760ab9),             # c02.c03
    (0x000004, 0x4ba90b59),             # c02.c05
    (0x000006, 0x4bdee9de),             # c02.c07
]
GFX_BYTE = [
    (0x200000, 0xae24bb19), (0x200001, 0xd34e271a),
    (0x200002, 0x3f70dd37), (0x200003, 0x7e69e2e6),
    (0x200004, 0x37c9b6c6), (0x200005, 0x2f1345b4),
    (0x200006, 0x3c2a212a), (0x200007, 0x889aac05),
    (0x280000, 0xbcc0f28c), (0x280001, 0x2a40166a),
    (0x280002, 0x20f85c03), (0x280003, 0x8426144b),
    (0x280004, 0xda088d61), (0x280005, 0x17e11df0),
    (0x280006, 0xf187ba1c), (0x280007, 0x29f79c78),
]

SND = 0x3692f6e5                     # c02.m1, 64 KB source split by ROM_CONTINUE
PCM_SIZE = 0x40000                   # MAME region is erased to 0xFF; no sample ROMs

# JTCORES cores/cps1/cfg/mame2mra.toml [header], setname "ghouls".
# 24-byte CPS-B/game configuration placed at header bytes 16-39.
GHOULS_CPSB = bytes.fromhex(
    "FF 00 FF FF FF FF 26 28 2A 2C 2E 00 00 30 "
    "02 04 08 30 0A 40 65 13 F1 00"
)


def make_header(main_len, snd_len, pcm_len):
    header = bytearray(b"\xff" * 64)
    # Region start offsets in KB, little-endian 16-bit.
    offsets = (main_len, main_len + snd_len, main_len + snd_len + pcm_len)
    for index, offset in enumerate(offsets):
        header[index * 2:index * 2 + 2] = (offset >> 10).to_bytes(2, "little")
    header[16:40] = GHOULS_CPSB
    return bytes(header)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)

    rom_zip = Path(sys.argv[1])
    out = Path(sys.argv[2] if len(sys.argv) > 2 else "arcade/ghouls")

    by_crc = {}
    with zipfile.ZipFile(rom_zip) as archive:
        for info in archive.infolist():
            if not info.is_dir():
                by_crc.setdefault(info.CRC, archive.read(info))

    def get_rom(crc, size):
        data = by_crc.get(crc)
        if data is None:
            sys.exit("Missing ROM with CRC32 %08x" % crc)
        if len(data) != size or zlib.crc32(data) != crc:
            sys.exit("ROM %08x has the wrong size or content (expected %d bytes)" %
                     (crc, size))
        return data

    # 68000 program ROMs.
    main_rom = bytearray(0x100000)
    for offset, even_crc, odd_crc in MAIN:
        even = get_rom(even_crc, 0x20000)
        odd = get_rom(odd_crc, 0x20000)
        main_rom[offset:offset + 0x40000:2] = even
        main_rom[offset + 1:offset + 0x40000:2] = odd

    # The final program ROM is loaded as 16-bit words without byte swapping.
    main_rom[MAIN_WORD[0]:MAIN_WORD[0] + 0x80000] = get_rom(MAIN_WORD[1], 0x80000)

    # CPS1 graphics region. The first four ROMs are 16-bit words on a 64-bit bus.
    gfx = bytearray(0x300000)
    for offset, crc in GFX_WORD:
        data = get_rom(crc, 0x80000)
        for index in range(0, 0x80000, 2):
            dest = offset + index * 4
            gfx[dest:dest + 2] = data[index:index + 2]

    # The remaining sixteen ROMs are byte-wide lanes on the same 64-bit bus.
    for offset, crc in GFX_BYTE:
        data = get_rom(crc, 0x10000)
        gfx[offset:offset + (len(data) - 1) * 8 + 1:8] = data

    # c02.m1 is 64 KB. MAME loads its first half at 0x00000 and continues
    # with its second half at 0x10000, leaving 0x08000-0x0ffff unused.
    snd_source = get_rom(SND, 0x10000)
    snd = bytearray(0x18000)
    snd[0x00000:0x08000] = snd_source[0x0000:0x8000]
    snd[0x10000:0x18000] = snd_source[0x8000:0x10000]

    # The World set has no OKI sample ROMs; MAME defines this region as ERASEFF.
    pcm = bytes([0xff]) * PCM_SIZE

    outputs = (
        ("ghouls_main.rom", bytes(main_rom)),
        ("ghouls_gfx.rom", bytes(gfx)),
        ("ghouls_snd.rom", bytes(snd)),
        ("ghouls_pcm.rom", pcm),
        ("ghouls_cfg.rom", make_header(len(main_rom), len(snd), len(pcm))),
    )

    out.mkdir(parents=True, exist_ok=True)
    for filename, data in outputs:
        (out / filename).write_bytes(data)
        print("%-16s %8d bytes  sha1 %s" %
              (filename, len(data), hashlib.sha1(data).hexdigest()))


if __name__ == "__main__":
    main()
