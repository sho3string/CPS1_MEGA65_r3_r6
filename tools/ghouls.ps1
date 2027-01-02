# Build the MEGA65 Ghouls'n Ghosts ROM files from a MAME ghouls zip (Windows PowerShell 5.1 or PowerShell 7).
# The chips are found by CRC32, so filenames inside the zip do not matter.
#
#   .\ghouls.ps1 [ghouls.zip] [-Out arcade\ghouls]
#
# Relative paths are relative to the folder of this script. Copy the output
# folder arcade\ghouls to the root of the SD card. ghouls.bat runs this script.
param(
    [Parameter(Position=0)][string]$Zip = 'ghouls.zip',
    [Alias('o')][string]$Out = 'arcade/ghouls'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# CRC32 and ROM interleaving in C# for speed.
if (-not ('GhoulsRom' -as [type])) {
    Add-Type -TypeDefinition @'
public static class GhoulsRom {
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
    public static void Interleave(byte[] dst, int off, byte[] even, byte[] odd) {
        for (int i = 0; i < even.Length; i++) {
            dst[off + 2 * i] = even[i];
            dst[off + 2 * i + 1] = odd[i];
        }
    }
    // ROM_LOAD64_WORD: one 16-bit word every 8 bytes.
    public static void Load64Word(byte[] dst, int off, byte[] src) {
        for (int i = 0; i < src.Length; i += 2) {
            dst[off + 4 * i] = src[i];
            dst[off + 4 * i + 1] = src[i + 1];
        }
    }
    // ROM_LOAD64_BYTE: one byte every 8 bytes.
    public static void Load64Byte(byte[] dst, int off, byte[] src) {
        for (int i = 0; i < src.Length; i++) dst[off + 8 * i] = src[i];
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

# All chips of the zip, by CRC32.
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
        $crc = '{0:x8}' -f [GhoulsRom]::Crc32($bytes)
        if (-not $chips.ContainsKey($crc)) { $chips[$crc] = $bytes }
    }
} finally { $archive.Dispose() }

function Chip([string]$crc, [int]$size) {
    if (-not $chips.ContainsKey($crc)) { throw "No chip with CRC32 $crc in $zipPath (is it the Ghouls'n Ghosts World set?)" }
    if ($chips[$crc].Length -ne $size) { throw "Chip $crc has the wrong size" }
    return ,$chips[$crc]
}

# Ghouls'n Ghosts (World, set name "ghouls"): 68000 program ROMs.
$mainChips = @(
    @(0x00000, '166a58a2', '7ac8407a'),   # c02.p1 / c02.p2
    @(0x40000, 'f734b2be', '03d3e714')    # c02.p3 / c02.p4
)
$mainWord = @(0x80000, '3ea1b0f2')        # c02.p5, ROM_LOAD16_WORD

# Graphics: 4 x 512 KB ROM_LOAD64_WORD, then 16 x 64 KB ROM_LOAD64_BYTE.
$gfxWord = @(
    @(0x000000, '0ba9c0b0'), @(0x000002, '5d760ab9'),
    @(0x000004, '4ba90b59'), @(0x000006, '4bdee9de')
)
$gfxByte = @(
    @(0x200000, 'ae24bb19'), @(0x200001, 'd34e271a'),
    @(0x200002, '3f70dd37'), @(0x200003, '7e69e2e6'),
    @(0x200004, '37c9b6c6'), @(0x200005, '2f1345b4'),
    @(0x200006, '3c2a212a'), @(0x200007, '889aac05'),
    @(0x280000, 'bcc0f28c'), @(0x280001, '2a40166a'),
    @(0x280002, '20f85c03'), @(0x280003, '8426144b'),
    @(0x280004, 'da088d61'), @(0x280005, '17e11df0'),
    @(0x280006, 'f187ba1c'), @(0x280007, '29f79c78')
)

$main = New-Object byte[] 0x100000
foreach ($m in $mainChips) {
    [GhoulsRom]::Interleave($main, $m[0], (Chip $m[1] 0x20000), (Chip $m[2] 0x20000))
}
[Array]::Copy((Chip $mainWord[1] 0x80000), 0, $main, $mainWord[0], 0x80000)

$gfx = New-Object byte[] 0x300000
foreach ($g in $gfxWord) { [GhoulsRom]::Load64Word($gfx, $g[0], (Chip $g[1] 0x80000)) }
foreach ($g in $gfxByte) { [GhoulsRom]::Load64Byte($gfx, $g[0], (Chip $g[1] 0x10000)) }

# c02.m1 is a contiguous 64 KB Z80 program ROM.
$snd = Chip '3692f6e5' 0x10000

# Ghouls'n Ghosts World has no OKI sample ROMs; the region is erased to 0xFF.
$pcm = New-Object byte[] 0x40000
for ($i = 0; $i -lt $pcm.Length; $i++) { $pcm[$i] = 0xFF }

# jtcps1 64-byte header: region offsets in KB and Ghouls CPS-B configuration.
$cfg = [byte[]](,0xFF * 64)
$offs = @((0x100000 -shr 10), ((0x100000 + $snd.Length) -shr 10), ((0x100000 + $snd.Length + $pcm.Length) -shr 10))
for ($i = 0; $i -lt 3; $i++) {
    $cfg[2 * $i] = $offs[$i] -band 0xFF
    $cfg[2 * $i + 1] = $offs[$i] -shr 8
}
$cpsb = @(0xFF,0x00,0xFF,0xFF,0xFF,0xFF,0x26,0x28,0x2A,0x2C,0x2E,0x00,0x00,0x30,0x02,0x04,0x08,0x30,0x0A,0x40,0x65,0x13,0xF1,0x00)
for ($i = 0; $i -lt $cpsb.Length; $i++) { $cfg[16 + $i] = $cpsb[$i] }

$roms = [ordered]@{
    'ghouls_main.rom' = $main
    'ghouls_gfx.rom'  = $gfx
    'ghouls_snd.rom'  = $snd
    'ghouls_pcm.rom'  = $pcm
    'ghouls_cfg.rom'  = $cfg
}

[System.IO.Directory]::CreateDirectory($Out) | Out-Null
Write-Host "Output directory: $Out"
foreach ($name in $roms.Keys) {
    $bytes = [byte[]]$roms[$name]
    [System.IO.File]::WriteAllBytes((Join-Path $Out $name), $bytes)
    '{0,-16} {1,8} bytes  CRC32 {2:X8}' -f $name, $bytes.Length, [GhoulsRom]::Crc32($bytes)
}
'Done. Copy these files to /arcade/ghouls on the SD card.'
