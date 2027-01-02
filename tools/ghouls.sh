#!/usr/bin/env bash
# Build the MEGA65 Ghouls'n Ghosts ROM files from a MAME ghouls zip (Linux / macOS).
# Chips are located by CRC32, so filenames inside the zip do not matter.
#
#   ./ghouls.sh [ghouls.zip] [-o arcade/ghouls]
#
# Copy the output folder arcade/ghouls to the root of the SD card.
# Needs perl with IO::Uncompress::Unzip and Compress::Raw::Zlib (standard perl modules).
set -euo pipefail
ZIP='ghouls.zip'; OUT='arcade/ghouls'
usage() { echo "Usage: $0 [ghouls.zip] [-o directory]"; }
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

# All chips of the zip, by CRC32.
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
    exists $chip{$c} or die "No chip with CRC32 $c in $zip (is it the Ghouls'n Ghosts World set?)\n";
    length $chip{$c} == $size or die "Chip $c has the wrong size\n";
    return $chip{$c};
}

# Ghouls'n Ghosts (World, set name "ghouls"): 68000 program ROMs.
my @main = ([0x00000, '166a58a2', '7ac8407a'],
            [0x40000, 'f734b2be', '03d3e714']);
my $main_word = chip('3ea1b0f2', 0x80000);

# Graphics: 4 x 512 KB ROM_LOAD64_WORD, then 16 x 64 KB ROM_LOAD64_BYTE.
my @gfx_word = ([0x000000, '0ba9c0b0'], [0x000002, '5d760ab9'],
                [0x000004, '4ba90b59'], [0x000006, '4bdee9de']);
my @gfx_byte = (
    [0x200000, 'ae24bb19'], [0x200001, 'd34e271a'],
    [0x200002, '3f70dd37'], [0x200003, '7e69e2e6'],
    [0x200004, '37c9b6c6'], [0x200005, '2f1345b4'],
    [0x200006, '3c2a212a'], [0x200007, '889aac05'],
    [0x280000, 'bcc0f28c'], [0x280001, '2a40166a'],
    [0x280002, '20f85c03'], [0x280003, '8426144b'],
    [0x280004, 'da088d61'], [0x280005, '17e11df0'],
    [0x280006, 'f187ba1c'], [0x280007, '29f79c78']
);

my $main = "\0" x 0x100000;
for my $m (@main) {
    my ($off, $e, $o) = ($m->[0], chip($m->[1], 0x20000), chip($m->[2], 0x20000));
    my $pair = '';
    $pair .= substr($e, $_, 1) . substr($o, $_, 1) for 0 .. 0x1ffff;
    substr($main, $off, 0x40000) = $pair;
}
substr($main, 0x80000, 0x80000) = $main_word;

my $gfx = "\0" x 0x300000;
for my $g (@gfx_word) {
    my ($off, $d) = ($g->[0], chip($g->[1], 0x80000));
    for (my $i = 0; $i < 0x80000; $i += 2) {
        substr($gfx, $off + $i * 4, 2) = substr($d, $i, 2);
    }
}
for my $g (@gfx_byte) {
    my ($off, $d) = ($g->[0], chip($g->[1], 0x10000));
    for (my $i = 0; $i < 0x10000; $i++) {
        substr($gfx, $off + $i * 8, 1) = substr($d, $i, 1);
    }
}

# c02.m1 is a contiguous 64 KB Z80 program ROM.
my $snd = chip('3692f6e5', 0x10000);

# No OKI sample ROMs: MAME region is ERASEFF.
my $pcm = "\xff" x 0x40000;

# jtcps1 64-byte header: region offsets in KB and Ghouls CPS-B configuration.
my $cfg = "\xff" x 64;
substr($cfg, 0, 6) = pack 'v3', 0x100000 >> 10,
    (0x100000 + length($snd)) >> 10,
    (0x100000 + length($snd) + length($pcm)) >> 10;
substr($cfg, 16, 24) = pack 'H*',
    'FF00FFFFFFFF26282A2C2E000030020408300A406513F100';

my @files = (['ghouls_main.rom', $main], ['ghouls_gfx.rom', $gfx],
             ['ghouls_snd.rom', $snd], ['ghouls_pcm.rom', $pcm],
             ['ghouls_cfg.rom', $cfg]);
for my $f (@files) {
    my ($name, $data) = @$f;
    open my $fh, '>:raw', "$out/$name" or die "$out/$name: $!\n";
    print {$fh} $data; close $fh or die $!;
    printf "%-16s %8d bytes  CRC32 %08X\n", $name, length $data, crc32($data);
}
print "Done. Copy these files to /arcade/ghouls on the SD card.\n";
PERL
