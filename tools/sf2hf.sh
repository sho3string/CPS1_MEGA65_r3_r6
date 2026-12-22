#!/usr/bin/env bash
# Build the MEGA65 SF2' Hyper Fighting ROM files from a MAME sf2hf (World 921209) or
# sf2hfu (USA 921209) zip (Linux / macOS). Same output as build_sf2ce_roms.py and sf2hf.ps1.
# The chips are found by CRC32, so the file names inside the zip don't matter.
#
#   ./sf2hf.sh [sf2hfu.zip] [-o arcade/sf2hf]
#
# With no zip given it takes sf2hf.zip or sf2hfu.zip from the current folder.
# Copy the output folder arcade/sf2hf to the root of the SD card.
# Needs perl with IO::Uncompress::Unzip and Compress::Raw::Zlib (standard perl modules).
set -euo pipefail
ZIP='sf2hf.zip'; OUT='arcade/sf2hf'
[[ -f "$ZIP" ]] || ZIP='sf2hfu.zip'
usage() { echo "Usage: $0 [sf2hfu.zip] [-o directory]"; }
if [[ $# -gt 0 && "$1" != -* ]]; then ZIP=$1; shift; fi
while (($#)); do
 case "$1" in
 -o|--out) [[ $# -ge 2 ]] || { usage; exit 1; }; OUT=$2; shift 2;;
 -h|--help) usage; exit 0;;
 *) usage >&2; exit 1;;
 esac
done
command -v perl >/dev/null || { echo "Missing perl" >&2; exit 1; }
[[ -f "$ZIP" ]] || { echo "ZIP not found: $ZIP" >&2; exit 1; }
mkdir -p "$OUT"

perl - "$ZIP" "$OUT" <<'PERL'
use strict; use warnings;
use IO::Uncompress::Unzip qw($UnzipError);
use Compress::Raw::Zlib qw(crc32);
my ($zip, $out) = @ARGV;

# All chips of the zip, by CRC32
my %chip;
my $z = IO::Uncompress::Unzip->new($zip) or die "Cannot open ZIP: $UnzipError\n";
for (;;) {
    my $data = '';
    my $buf;
    while ((my $n = $z->read($buf)) > 0) { $data .= $buf }
    my $c = sprintf '%08x', crc32($data);
    $chip{$c} = $data if length $data && !exists $chip{$c};
    last unless $z->nextStream();
}
sub chip {
    my ($c, $size) = @_;
    exists $chip{$c} or die "No chip with CRC32 $c in $zip (it must be a full set, with the graphics and sound chips)\n";
    length $chip{$c} == $size or die "Chip $c has the wrong size\n";
    return $chip{$c};
}

# MAME cps1.cpp: 68000 program, 512 KB each, at 0x000000, 0x080000, 0x100000. Only the first chip differs.
my ($game, @main);
if (exists $chip{'2dd72514'}) {
    $game = 'Hyper Fighting (World 921209)'; @main = ('2dd72514', 'aea6e035', 'fd200288');   # s2te_23.8f, s2te_22.7f, s2te_21.6f
} elsif (exists $chip{'89a1fc38'}) {
    $game = 'Hyper Fighting (USA 921209)';   @main = ('89a1fc38', 'aea6e035', 'fd200288');   # s2tu_23.8f, s2tu_22.7f, s2tu_21.6f
} else {
    die "No Hyper Fighting program (sf2hf World or sf2hfu USA set) in $zip\n";
}
# Graphics, ROM_LOAD64_WORD: (region offset, chip), 512 KB each
my @gfx = ([0x000000, '03b0d852'], [0x000002, '840289ec'], [0x000004, 'cdb5f027'], [0x000006, 'e2799472'],
           [0x200000, 'ba8a2761'], [0x200002, 'e584bfb5'], [0x200004, '21e3f87d'], [0x200006, 'befc47df'],
           [0x400000, '960687d5'], [0x400002, '978ecd18'], [0x400004, 'd6ec9a0a'], [0x400006, 'ed2c67f6']);

# ROM_LOAD16_WORD_SWAP: swap the bytes of each 16-bit word
my $main = join '', map { pack 'n*', unpack 'v*', chip($_, 0x80000) } @main;

my $gfx = "\0" x 0x600000;
for my $g (@gfx) {
    my ($off, $d) = ($g->[0], chip($g->[1], 0x80000));
    for (my $i = 0; $i < 0x80000; $i += 2) {       # one 16-bit word every 8 bytes
        substr($gfx, $off + $i * 4, 2) = substr($d, $i, 2);
    }
}

my $snd = chip('08f6b60e', 0x10000);                               # s92_09.11a
my $pcm = chip('7f162009', 0x20000) . chip('beade53f', 0x20000);   # s92_18.11c, s92_19.12c

# jtcps1 64-byte header (see build_sf2ce_roms.py): region offsets in KB, CPS-B and mapper settings, 12 MHz flag
my $cfg = "\xff" x 64;
substr($cfg, 0, 6) = pack 'v3', 0x180000 >> 10, 0x190000 >> 10, 0x1D0000 >> 10;
substr($cfg, 16, 24) = pack 'H*', '32FF0002040626282A2C2E360030020408301F40C873F709';

my @files = (['sf2hf_main.rom', $main], ['sf2hf_gfx.rom', $gfx], ['sf2hf_snd.rom', $snd],
             ['sf2hf_pcm.rom', $pcm], ['sf2hf_cfg.rom', $cfg]);
print "Game: $game\n";
for my $f (@files) {
    my ($name, $data) = @$f;
    open my $fh, '>:raw', "$out/$name" or die "$out/$name: $!\n";
    print {$fh} $data; close $fh or die $!;
    printf "%-14s %8d bytes  CRC32 %08X\n", $name, length $data, crc32($data);
}
print "Done. Copy these files to /arcade/sf2hf on the SD card.\n";
PERL
