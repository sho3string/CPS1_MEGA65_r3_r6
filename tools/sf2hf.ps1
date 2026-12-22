# Build the MEGA65 SF2' Hyper Fighting ROM files from a MAME sf2hf (World 921209) or sf2hfu (USA 921209)
# zip (Windows PowerShell 5.1 or PowerShell 7). Same output as build_sf2ce_roms.py and sf2hf.sh.
# The chips are found by CRC32, so the file names inside the zip don't matter.
#
#   .\sf2hf.ps1 [sf2hfu.zip] [-Out arcade/sf2hf]
#
# With no zip given it takes sf2hf.zip or sf2hfu.zip from the folder of this script.
# Relative paths are relative to that folder too. Copy the output folder arcade/sf2hf
# to the root of the SD card. sf2hf.bat runs this script.
param(
    [Parameter(Position=0)][string]$Zip = '',
    [Alias('o')][string]$Out = 'arcade/sf2hf'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# CRC32 and byte shuffling in C#: a PowerShell loop over 8 MB would take minutes
if (-not ('Sf2HfRom' -as [type])) {
    Add-Type -TypeDefinition @'
public static class Sf2HfRom {
    static readonly uint[] Table = MakeTable();
    static uint[] MakeTable() {
        uint[] t = new uint[256];
        for (uint n = 0; n < 256; n++) {
            uint c = n;
            for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            t[n] = c;
        }
        return t;
    }
    public static uint Crc32(byte[] data) {
        uint c = 0xFFFFFFFFu;
        foreach (byte b in data) c = Table[(c ^ b) & 0xFF] ^ (c >> 8);
        return c ^ 0xFFFFFFFFu;
    }
    // 68000 program, ROM_LOAD16_WORD_SWAP: swap the bytes of each 16-bit word, from offset
    public static void LoadSwapped(byte[] dst, int off, byte[] src) {
        for (int i = 0; i < src.Length; i += 2) { dst[off + i] = src[i + 1]; dst[off + i + 1] = src[i]; }
    }
    // Graphics, ROM_LOAD64_WORD: one 16-bit word every 8 bytes, from offset
    public static void Load64Word(byte[] dst, int off, byte[] src) {
        for (int i = 0; i < src.Length; i += 2) { dst[off + 4 * i] = src[i]; dst[off + 4 * i + 1] = src[i + 1]; }
    }
}
'@
}

$baseDir = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($baseDir)) { $baseDir = (Get-Location).Path }
if (-not $Zip) {
    $Zip = 'sf2hf.zip'
    if (-not (Test-Path -LiteralPath (Join-Path $baseDir $Zip))) { $Zip = 'sf2hfu.zip' }
}
if (-not [System.IO.Path]::IsPathRooted($Zip)) { $Zip = Join-Path $baseDir $Zip }
if (-not [System.IO.Path]::IsPathRooted($Out)) { $Out = Join-Path $baseDir $Out }
$Out = [System.IO.Path]::GetFullPath($Out)
if (-not (Test-Path -LiteralPath $Zip)) { throw "ZIP not found: $Zip" }
$zipPath = (Resolve-Path -LiteralPath $Zip).Path

# All chips of the zip, by CRC32
$chips = @{}
$archive = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
try {
    foreach ($entry in $archive.Entries) {
        if ($entry.Length -eq 0) { continue }
        $stream = $entry.Open()
        try {
            $mem = [System.IO.MemoryStream]::new()
            try { $stream.CopyTo($mem); $bytes = $mem.ToArray() } finally { $mem.Dispose() }
        } finally { $stream.Dispose() }
        $crc = '{0:x8}' -f [Sf2HfRom]::Crc32($bytes)
        if (-not $chips.ContainsKey($crc)) { $chips[$crc] = $bytes }
    }
} finally { $archive.Dispose() }

function Chip([string]$crc, [int]$size) {
    if (-not $chips.ContainsKey($crc)) { throw "No chip with CRC32 $crc in $zipPath (it must be a full set, with the graphics and sound chips)" }
    if ($chips[$crc].Length -ne $size) { throw "Chip $crc has the wrong size" }
    return ,$chips[$crc]
}

# MAME cps1.cpp: 68000 program, 512 KB each, at 0x000000, 0x080000, 0x100000. Only the first chip differs.
if ($chips.ContainsKey('2dd72514')) {
    $game = 'Hyper Fighting (World 921209)'; $mainChips = @('2dd72514', 'aea6e035', 'fd200288')   # s2te_23.8f, s2te_22.7f, s2te_21.6f
} elseif ($chips.ContainsKey('89a1fc38')) {
    $game = 'Hyper Fighting (USA 921209)';   $mainChips = @('89a1fc38', 'aea6e035', 'fd200288')   # s2tu_23.8f, s2tu_22.7f, s2tu_21.6f
} else {
    throw "No Hyper Fighting program (sf2hf World or sf2hfu USA set) in $zipPath"
}
# Graphics, ROM_LOAD64_WORD: (region offset, chip), 512 KB each
$gfxChips = @(
    @(0x000000, '03b0d852'), @(0x000002, '840289ec'), @(0x000004, 'cdb5f027'), @(0x000006, 'e2799472'),
    @(0x200000, 'ba8a2761'), @(0x200002, 'e584bfb5'), @(0x200004, '21e3f87d'), @(0x200006, 'befc47df'),
    @(0x400000, '960687d5'), @(0x400002, '978ecd18'), @(0x400004, 'd6ec9a0a'), @(0x400006, 'ed2c67f6')
)

$main = New-Object byte[] 0x180000
for ($i = 0; $i -lt 3; $i++) { [Sf2HfRom]::LoadSwapped($main, $i * 0x80000, (Chip $mainChips[$i] 0x80000)) }

$gfx = New-Object byte[] 0x600000
foreach ($g in $gfxChips) { [Sf2HfRom]::Load64Word($gfx, $g[0], (Chip $g[1] 0x80000)) }

$snd = Chip '08f6b60e' 0x10000                                         # s92_09.11a
$pcm = [byte[]]((Chip '7f162009' 0x20000) + (Chip 'beade53f' 0x20000))  # s92_18.11c, s92_19.12c

# jtcps1 64-byte header (see build_sf2ce_roms.py): region offsets in KB, CPS-B and mapper settings, 12 MHz flag
$cfg = [byte[]](,0xFF * 64)
$offs = @((0x180000 -shr 10), (0x190000 -shr 10), (0x1D0000 -shr 10))
for ($i = 0; $i -lt 3; $i++) { $cfg[2 * $i] = $offs[$i] -band 0xFF; $cfg[2 * $i + 1] = $offs[$i] -shr 8 }
$cpsb = @(0x32,0xFF,0x00,0x02,0x04,0x06,0x26,0x28,0x2A,0x2C,0x2E,0x36,0x00,0x30,0x02,0x04,0x08,0x30,0x1F,0x40,0xC8,0x73,0xF7,0x09)
for ($i = 0; $i -lt $cpsb.Length; $i++) { $cfg[16 + $i] = $cpsb[$i] }

$roms = [ordered]@{
    'sf2hf_main.rom' = $main
    'sf2hf_gfx.rom'  = $gfx
    'sf2hf_snd.rom'  = $snd
    'sf2hf_pcm.rom'  = $pcm
    'sf2hf_cfg.rom'  = $cfg
}

try {
    [System.IO.Directory]::CreateDirectory($Out) | Out-Null
} catch {
    throw "Cannot create output directory '$Out'. Check folder permissions or specify -Out with a writable path. $($_.Exception.Message)"
}
Write-Host "Game: $game"
Write-Host "Output directory: $Out"
foreach ($name in $roms.Keys) {
    $bytes = [byte[]]$roms[$name]
    [System.IO.File]::WriteAllBytes((Join-Path $Out $name), $bytes)
    '{0,-14} {1,8} bytes  CRC32 {2:X8}' -f $name, $bytes.Length, [Sf2HfRom]::Crc32($bytes)
}
'Done. Copy these files to /arcade/sf2hf on the SD card.'
