#!/usr/bin/env python3
"""Build the SF2 (World, sf2 / sf2e) ROM files for the MEGA65 core from a MAME romset zip.

Files are found by CRC32, so old file names (sf2_05.bin, sf2e.30g, ...) work too.
Usage:
    python3 tools/build_sf2_roms.py sf2.zip [output_folder]
Output (copy the folder arcade/sf2 to the root of the SD card):
    sf2_main.rom  1 MB   68000 program, 68000 byte order (address 0 first)
    sf2_gfx.rom   6 MB   graphics, MAME "gfx" region layout (ROM_LOAD64_WORD interleave)
    sf2_snd.rom  64 KB   Z80 program (sf2_9.12a as is)
    sf2_pcm.rom 256 KB   OKI MSM6295 samples
    sf2_cfg.rom  64 B    jtcps1 game header (CPS-B and layer settings)
"""
import hashlib
import sys
import zipfile
import zlib
from pathlib import Path

# MAME sf2 (World 910522, sf2e_*g set) from cps1mult / cps1.cpp
MAIN = [  # (offset, even byte CRC, odd byte CRC), 128 KB each
    (0x00000, 0xfe39ee33, 0xfb92cd74),   # sf2e_30g.11e / sf2e_37g.11f
    (0x40000, 0x69a0a301, 0x5e22db70),   # sf2e_31g.12e / sf2e_38g.12f
    (0x80000, 0x8bf9f1e5, 0x626ef934),   # sf2e_28g.9e  / sf2e_35g.9f
    (0xc0000, 0xbb4af315, 0xc02a13eb),   # sf2_29b.10e  / sf2_36b.10f
]
GFX = [  # (region offset, CRC) of ROM_LOAD64_WORD, 512 KB each
    (0x000000, 0x22c9cc8e), (0x000002, 0x57213be8), (0x000004, 0xba529b4f), (0x000006, 0x4b1b33a8),  # 5m 7m 1m 3m
    (0x200000, 0x2c7e2229), (0x200002, 0xb5548f17), (0x200004, 0x14b84312), (0x200006, 0x5e9cd89a),  # 6m 8m 2m 4m
    (0x400000, 0x994bfa58), (0x400002, 0x3e66ad9d), (0x400004, 0xc1befaa8), (0x400006, 0x0627c831),  # 13m 15m 9m 11m
]
SND = 0xa4823a1b                       # sf2_9.12a
PCM = [0x7f162009, 0xbeade53f]         # sf2_18.11c, sf2_19.12c

# jtcps1 64-byte header, as jtframe's MRA tool builds it from jtcores
# cores/cps1/cfg/mame2mra.toml ([header], setname "sf2"; jtcores 8956118):
#   fill 0xFF
#   bytes  0-5   region offsets (audiocpu, oki, gfx) in KB, little-endian 16-bit;
#                only used by jtframe's single-file downloader, not by the MEGA65 loader
#   bytes 16-39  CPS-B configuration (jtcps1_romcfg sends bytes 8-39 to the CPS-B block);
#                byte 39 bit 7 = Pang! 3 decryption (off)
#   byte  40     joymode (0xFF: no dial)
SF2_CPSB = bytes.fromhex('32 41 FF FF FF FF 26 28 2A 2C 2E 36 00 30 08 10 20 00 23 40 C8 73 F7 08')


def header(main_len, snd_len, pcm_len):
    h = bytearray(b'\xff' * 64)
    offs = [main_len, main_len + snd_len, main_len + snd_len + pcm_len]
    for i, o in enumerate(offs):
        h[2 * i:2 * i + 2] = (o >> 10).to_bytes(2, 'little')
    h[16:40] = SF2_CPSB
    return bytes(h)


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    out = Path(sys.argv[2] if len(sys.argv) > 2 else 'arcade/sf2')
    by_crc = {}
    with zipfile.ZipFile(sys.argv[1]) as z:
        for info in z.infolist():
            if not info.is_dir():
                by_crc.setdefault(info.CRC, z.read(info))

    def get(crc, size):
        data = by_crc.get(crc)
        if data is None:
            sys.exit('missing ROM with CRC %08x' % crc)
        if len(data) != size or zlib.crc32(data) != crc:
            sys.exit('ROM %08x has the wrong size or content' % crc)
        return data

    main_rom = bytearray(0x100000)
    for off, even, odd in MAIN:
        e, o = get(even, 0x20000), get(odd, 0x20000)
        main_rom[off:off + 0x40000:2] = e
        main_rom[off + 1:off + 0x40000:2] = o

    gfx = bytearray(0x600000)
    for off, crc in GFX:
        d = get(crc, 0x80000)
        for i in range(0, 0x80000, 2):          # one 16-bit word every 8 bytes
            gfx[off + i * 4:off + i * 4 + 2] = d[i:i + 2]

    snd = get(SND, 0x10000)
    pcm = get(PCM[0], 0x20000) + get(PCM[1], 0x20000)

    out.mkdir(parents=True, exist_ok=True)
    for name, data in (('sf2_main.rom', main_rom), ('sf2_gfx.rom', gfx),
                       ('sf2_snd.rom', snd), ('sf2_pcm.rom', pcm),
                       ('sf2_cfg.rom', header(len(main_rom), len(snd), len(pcm)))):
        (out / name).write_bytes(data)
        print('%-13s %8d bytes  sha1 %s' % (name, len(data), hashlib.sha1(data).hexdigest()))


if __name__ == '__main__':
    main()
