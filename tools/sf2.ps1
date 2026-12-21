# Build the MEGA65 Street Fighter II ROM files from a MAME sf2 zip (Windows PowerShell 5.1 or PowerShell 7).
# Same output as build_sf2_roms.py and sf2.sh. The chips are found by CRC32,
# so old and new file names inside the zip work (sf2_05.bin, sf2e_30g.11e, ...).
#
#   .\sf2.ps1 [sf2.zip] [-Out arcade/sf2]
#
# Relative paths are relative to the folder of this script. Copy the output
# folder arcade/sf2 to the root of the SD card. sf2.bat runs this script.
param(
    [Parameter(Position=0)][string]$Zip = 'sf2.zip',
    [Alias('o')][string]$Out = 'arcade/sf2'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# CRC32 and byte shuffling in C#: a PowerShell loop over 7 MB would take minutes
if (-not ('Sf2Rom' -as [type])) {
    Add-Type -TypeDefinition @'
public static class Sf2Rom {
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
    // 68000 program: even chip to even bytes, odd chip to odd bytes, from offset
    public static void Interleave(byte[] dst, int off, byte[] even, byte[] odd) {
        for (int i = 0; i < even.Length; i++) { dst[off + 2 * i] = even[i]; dst[off + 2 * i + 1] = odd[i]; }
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
        $crc = '{0:x8}' -f [Sf2Rom]::Crc32($bytes)
        if (-not $chips.ContainsKey($crc)) { $chips[$crc] = $bytes }
    }
} finally { $archive.Dispose() }

function Chip([string]$crc, [int]$size) {
    if (-not $chips.ContainsKey($crc)) { throw "No chip with CRC32 $crc in $zipPath (is it the sf2 World set?)" }
    if ($chips[$crc].Length -ne $size) { throw "Chip $crc has the wrong size" }
    return ,$chips[$crc]
}

# MAME sf2 (World 910522): 68000 program, (offset, even byte chip, odd byte chip), 128 KB each
$mainChips = @(
    @(0x00000, 'fe39ee33', 'fb92cd74'),   # sf2e_30g.11e / sf2e_37g.11f
    @(0x40000, '69a0a301', '5e22db70'),   # sf2e_31g.12e / sf2e_38g.12f
    @(0x80000, '8bf9f1e5', '626ef934'),   # sf2e_28g.9e  / sf2e_35g.9f
    @(0xc0000, 'bb4af315', 'c02a13eb')    # sf2_29b.10e  / sf2_36b.10f
)
# Graphics, ROM_LOAD64_WORD: (region offset, chip), 512 KB each
$gfxChips = @(
    @(0x000000, '22c9cc8e'), @(0x000002, '57213be8'), @(0x000004, 'ba529b4f'), @(0x000006, '4b1b33a8'),
    @(0x200000, '2c7e2229'), @(0x200002, 'b5548f17'), @(0x200004, '14b84312'), @(0x200006, '5e9cd89a'),
    @(0x400000, '994bfa58'), @(0x400002, '3e66ad9d'), @(0x400004, 'c1befaa8'), @(0x400006, '0627c831')
)

$main = New-Object byte[] 0x100000
foreach ($m in $mainChips) { [Sf2Rom]::Interleave($main, $m[0], (Chip $m[1] 0x20000), (Chip $m[2] 0x20000)) }

$gfx = New-Object byte[] 0x600000
foreach ($g in $gfxChips) { [Sf2Rom]::Load64Word($gfx, $g[0], (Chip $g[1] 0x80000)) }

$snd = Chip 'a4823a1b' 0x10000                                         # sf2_9.12a
$pcm = [byte[]]((Chip '7f162009' 0x20000) + (Chip 'beade53f' 0x20000))  # sf2_18.11c, sf2_19.12c

# jtcps1 64-byte header (see build_sf2_roms.py): region offsets in KB, CPS-B settings for sf2
$cfg = [byte[]](,0xFF * 64)
$offs = @((0x100000 -shr 10), (0x110000 -shr 10), (0x150000 -shr 10))
for ($i = 0; $i -lt 3; $i++) { $cfg[2 * $i] = $offs[$i] -band 0xFF; $cfg[2 * $i + 1] = $offs[$i] -shr 8 }
$cpsb = @(0x32,0x41,0xFF,0xFF,0xFF,0xFF,0x26,0x28,0x2A,0x2C,0x2E,0x36,0x00,0x30,0x08,0x10,0x20,0x00,0x23,0x40,0xC8,0x73,0xF7,0x08)
for ($i = 0; $i -lt $cpsb.Length; $i++) { $cfg[16 + $i] = $cpsb[$i] }

$roms = [ordered]@{
    'sf2_main.rom' = $main
    'sf2_gfx.rom'  = $gfx
    'sf2_snd.rom'  = $snd
    'sf2_pcm.rom'  = $pcm
    'sf2_cfg.rom'  = $cfg
}

try {
    [System.IO.Directory]::CreateDirectory($Out) | Out-Null
} catch {
    throw "Cannot create output directory '$Out'. Check folder permissions or specify -Out with a writable path. $($_.Exception.Message)"
}
Write-Host "Output directory: $Out"
foreach ($name in $roms.Keys) {
    $bytes = [byte[]]$roms[$name]
    [System.IO.File]::WriteAllBytes((Join-Path $Out $name), $bytes)
    '{0,-13} {1,8} bytes  CRC32 {2:X8}' -f $name, $bytes.Length, [Sf2Rom]::Crc32($bytes)
}
'Done. Copy these files to /arcade/sf2 on the SD card.'
