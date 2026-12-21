#!/usr/bin/env bash
# Build the MEGA65 Street Fighter II ROM files from a MAME sf2 zip (Linux / macOS).
# Same output as build_sf2_roms.py and sf2.ps1. The chips are found by CRC32,
# so old and new file names inside the zip work (sf2_05.bin, sf2e_30g.11e, ...).
#
#   ./sf2.sh [sf2.zip] [-o arcade/sf2]
#
# Copy the output folder arcade/sf2 to the root of the SD card.
# Needs perl with IO::Uncompress::Unzip and Compress::Raw::Zlib (standard perl modules).
set -euo pipefail
ZIP='sf2.zip'; OUT='arcade/sf2'
usage() { echo "Usage: $0 [sf2.zip] [-o directory]"; }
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
    exists $chip{$c} or die "No chip with CRC32 $c in $zip (is it the sf2 World set?)\n";
    length $chip{$c} == $size or die "Chip $c has the wrong size\n";
    return $chip{$c};
}

# MAME sf2 (World 910522): 68000 program, (offset, even byte chip, odd byte chip), 128 KB each
my @main = ([0x00000, 'fe39ee33', 'fb92cd74'],   # sf2e_30g.11e / sf2e_37g.11f
            [0x40000, '69a0a301', '5e22db70'],   # sf2e_31g.12e / sf2e_38g.12f
            [0x80000, '8bf9f1e5', '626ef934'],   # sf2e_28g.9e  / sf2e_35g.9f
            [0xc0000, 'bb4af315', 'c02a13eb']);  # sf2_29b.10e  / sf2_36b.10f
# Graphics, ROM_LOAD64_WORD: (region offset, chip), 512 KB each
my @gfx = ([0x000000, '22c9cc8e'], [0x000002, '57213be8'], [0x000004, 'ba529b4f'], [0x000006, '4b1b33a8'],
           [0x200000, '2c7e2229'], [0x200002, 'b5548f17'], [0x200004, '14b84312'], [0x200006, '5e9cd89a'],
           [0x400000, '994bfa58'], [0x400002, '3e66ad9d'], [0x400004, 'c1befaa8'], [0x400006, '0627c831']);

my $main = "\0" x 0x100000;
for my $m (@main) {
    my ($off, $e, $o) = ($m->[0], chip($m->[1], 0x20000), chip($m->[2], 0x20000));
    my $pair = '';
    $pair .= substr($e, $_, 1) . substr($o, $_, 1) for 0 .. 0x1ffff;
    substr($main, $off, 0x40000) = $pair;
}

my $gfx = "\0" x 0x600000;
for my $g (@gfx) {
    my ($off, $d) = ($g->[0], chip($g->[1], 0x80000));
    for (my $i = 0; $i < 0x80000; $i += 2) {       # one 16-bit word every 8 bytes
        substr($gfx, $off + $i * 4, 2) = substr($d, $i, 2);
    }
}

my $snd = chip('a4823a1b', 0x10000);                               # sf2_9.12a
my $pcm = chip('7f162009', 0x20000) . chip('beade53f', 0x20000);   # sf2_18.11c, sf2_19.12c

# jtcps1 64-byte header (see build_sf2_roms.py): region offsets in KB, CPS-B settings for sf2
my $cfg = "\xff" x 64;
substr($cfg, 0, 6) = pack 'v3', 0x100000 >> 10, 0x110000 >> 10, 0x150000 >> 10;
substr($cfg, 16, 24) = pack 'H*', '3241FFFFFFFF26282A2C2E3600300810200023 40C873F708' =~ s/ //gr;

my @files = (['sf2_main.rom', $main], ['sf2_gfx.rom', $gfx], ['sf2_snd.rom', $snd],
             ['sf2_pcm.rom', $pcm], ['sf2_cfg.rom', $cfg]);
for my $f (@files) {
    my ($name, $data) = @$f;
    open my $fh, '>:raw', "$out/$name" or die "$out/$name: $!\n";
    print {$fh} $data; close $fh or die $!;
    printf "%-13s %8d bytes  CRC32 %08X\n", $name, length $data, crc32($data);
}
print "Done. Copy these files to /arcade/sf2 on the SD card.\n";
PERL
