#!/usr/bin/env python3
"""Build the MEGA65 ROM files for Street Fighter II' Champion Edition or Hyper Fighting
(MAME sf2ce, sf2hf World or sf2hfu USA sets) from a MAME romset zip.

Files are found by CRC32, so file names inside the zip don't matter. The two games share
all graphics and sound chips; only the three program chips differ. The output names are
sf2ce_* or sf2hf_* whatever the region, because those are the names the cores load.
Usage:
    python3 tools/build_sf2ce_roms.py sf2ce.zip [output_folder]      (the game is detected)
Output (copy the folder arcade/sf2ce or arcade/sf2hf to the root of the SD card):
    <game>_main.rom  1.5 MB   68000 program, 68000 byte order (address 0 first)
    <game>_gfx.rom   6 MB     graphics, MAME "gfx" region layout (ROM_LOAD64_WORD interleave)
    <game>_snd.rom   64 KB    Z80 program
    <game>_pcm.rom   256 KB   OKI MSM6295 samples
    <game>_cfg.rom   64 B     jtcps1 game header (CPS-B, mapper, 12 MHz flag)
"""
import hashlib
import sys
import zipfile
import zlib
from pathlib import Path

# MAME cps1.cpp, ROM_LOAD16_WORD_SWAP, 512 KB each, at 0x000000, 0x080000, 0x100000
PROGRAMS = {
    'sf2ce':  (0x0aaa1a3a, 0x2bbe15ed, 0x925a7877),    # s92e_23b.8f, s92_22b.7f, s92_21a.6f
    'sf2hf':  (0x2dd72514, 0xaea6e035, 0xfd200288),    # s2te_23.8f,  s2te_22.7f, s2te_21.6f
    'sf2hfu': (0x89a1fc38, 0xaea6e035, 0xfd200288),    # s2tu_23.8f,  s2tu_22.7f, s2tu_21.6f
}
NAMES = {'sf2ce': "Champion Edition (World 920513)", 'sf2hf': "Hyper Fighting (World 921209)",
         'sf2hfu': "Hyper Fighting (USA 921209)"}
GFX = [  # (region offset, CRC) of ROM_LOAD64_WORD, 512 KB each
    (0x000000, 0x03b0d852), (0x000002, 0x840289ec), (0x000004, 0xcdb5f027), (0x000006, 0xe2799472),  # 1m 3m 2m 4m
    (0x200000, 0xba8a2761), (0x200002, 0xe584bfb5), (0x200004, 0x21e3f87d), (0x200006, 0xbefc47df),  # 5m 7m 6m 8m
    (0x400000, 0x960687d5), (0x400002, 0x978ecd18), (0x400004, 0xd6ec9a0a), (0x400006, 0xed2c67f6),  # 10m 12m 11m 13m
]
SND = 0x08f6b60e                       # s92_09.11a
PCM = [0x7f162009, 0xbeade53f]         # s92_18.11c, s92_19.12c

# Header bytes 16-39 from jtcores cores/cps1/cfg/mame2mra.toml, the line for sf2ce and sf2hf:
# CPS-B-21 default registers, mapper S9263B (0x1F), bit 0 of the last byte = 12 MHz 68000
CPSB = bytes.fromhex('32 FF 00 02 04 06 26 28 2A 2C 2E 36 00 30 02 04 08 30 1F 40 C8 73 F7 09')


def header(main_len, snd_len, pcm_len):
    h = bytearray(b'\xff' * 64)
    offs = [main_len, main_len + snd_len, main_len + snd_len + pcm_len]
    for i, o in enumerate(offs):
        h[2 * i:2 * i + 2] = (o >> 10).to_bytes(2, 'little')
    h[16:40] = CPSB
    return bytes(h)


def swap16(d):
    out = bytearray(len(d))
    out[0::2], out[1::2] = d[1::2], d[0::2]
    return out


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    by_crc = {}
    with zipfile.ZipFile(sys.argv[1]) as z:
        for info in z.infolist():
            if not info.is_dir():
                by_crc.setdefault(info.CRC, z.read(info))

    games = [g for g, crcs in PROGRAMS.items() if all(c in by_crc for c in crcs)]
    if not games:
        sys.exit('No complete program set of sf2ce, sf2hf or sf2hfu in this zip')
    romset = games[0]
    game = romset[:5]
    out = Path(sys.argv[2] if len(sys.argv) > 2 else 'arcade/' + game)

    def get(crc, size):
        data = by_crc.get(crc)
        if data is None:
            sys.exit('missing ROM with CRC %08x' % crc)
        if len(data) != size:
            sys.exit('ROM %08x has the wrong size' % crc)
        return data

    main_rom = b''.join(bytes(swap16(get(c, 0x80000))) for c in PROGRAMS[romset])
    if b'STREET FIGHTER' not in main_rom:         # readable only in 68000 byte order
        sys.exit('the 68000 program has the wrong byte order')

    gfx = bytearray(0x600000)
    for off, crc in GFX:
        d = get(crc, 0x80000)
        gfx[off + 0:off + 0x200000:8] = d[0::2]
        gfx[off + 1:off + 0x200000:8] = d[1::2]

    snd = get(SND, 0x10000)
    pcm = get(PCM[0], 0x20000) + get(PCM[1], 0x20000)

    out.mkdir(parents=True, exist_ok=True)
    print('Game: ' + NAMES[romset])
    for name, data in (('main', main_rom), ('gfx', gfx), ('snd', snd), ('pcm', pcm),
                       ('cfg', header(len(main_rom), len(snd), len(pcm)))):
        fn = '%s_%s.rom' % (game, name)
        (out / fn).write_bytes(data)
        print('%-15s %8d bytes  sha1 %s' % (fn, len(data), hashlib.sha1(data).hexdigest()))


if __name__ == '__main__':
    main()
