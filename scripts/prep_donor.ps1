# Prepares a donor combiloader read for the SIMEMU "oracle" (mileage + VIN + immo) test.
#
# Usage (PowerShell):
#   .\scripts\prep_donor.ps1 <donor.bin> <donor.eep>
#
#   donor.bin = 3 MB combiloader PFlash read (CAL + chip UID, no CBOOT/ASW)
#   donor.eep = 192 KB DFlash / immo read
#
# Produces (overwrites) in vault/firmwares/ecu/bench/:
#   sboot.bin  = rom/sboot.bin + the donor UID patched at 0x14200
#   dflash.bin = donor.eep zero-padded to 256 KB (0x40000)
#
# The bootable 4 MB PFlash (CBOOT + ASW + CAL) is NOT produced here - copy the stock
# FL_8V0906264H__0005.bin into vault/firmwares/ecu/bench/8V0906264H__0005.bin yourself.

param(
    [Parameter(Mandatory = $true)][string]$PFlash,
    [Parameter(Mandatory = $true)][string]$Eeprom
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot           # scripts/ -> repo root
$rom = Join-Path $root 'rom\sboot.bin'
$bench = Join-Path $root 'vault\firmwares\ecu\bench'
if (-not (Test-Path $bench)) { New-Item -ItemType Directory -Force -Path $bench | Out-Null }

$pf = [IO.File]::ReadAllBytes($PFlash)
if ($pf.Length -lt 0x14300) { throw "$PFlash too short ($($pf.Length) bytes)" }
$uid = $pf[0x14200..(0x14200 + 11)]
$uidHex = ($uid | ForEach-Object { $_.ToString('X2') }) -join ' '
if (($uid | Where-Object { $_ -ne 0 }).Count -eq 0) {
    throw "UID @ 0x14200 is all zeros - $PFlash has no SBOOT/UID region (not a combiloader read?)"
}

# sboot.bin = rom/sboot.bin + donor UID
$sb = [IO.File]::ReadAllBytes($rom)
[Array]::Copy($uid, 0, $sb, 0x14200, 12)
[IO.File]::WriteAllBytes((Join-Path $bench 'sboot.bin'), $sb)

# dflash.bin = donor .eep zero-padded to 256 KB
$eep = [IO.File]::ReadAllBytes($Eeprom)
if ($eep.Length -gt 0x40000) { throw "$Eeprom too large ($($eep.Length) bytes)" }
$out = New-Object byte[] 0x40000
[Array]::Copy($eep, $out, $eep.Length)
[IO.File]::WriteAllBytes((Join-Path $bench 'dflash.bin'), $out)

Write-Output "UID: $uidHex"
Write-Output "sboot.bin  -> vault/firmwares/ecu/bench/sboot.bin (112 KB, donor UID)"
Write-Output "dflash.bin -> vault/firmwares/ecu/bench/dflash.bin (256 KB)"
Write-Output ""
Write-Output "Next: copy the bootable 4 MB stock PFlash to vault/firmwares/ecu/bench/8V0906264H__0005.bin, then run:"
Write-Output '  $env:SIMEMU_IMMO="dump"; cargo run --release -- studio'
