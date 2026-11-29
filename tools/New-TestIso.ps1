<#
.SYNOPSIS
    Teszt ISO készítése virtuális géphez (VirtualBox, Hyper-V): a "pendrive" helyett.

.DESCRIPTION
    Az ISO gyökerébe kerül az autounattend.xml és – hacsak nem adod meg az -UnattendOnly
    kapcsolót – a windows-setup mappa (setup.ps1, bootstrap.ps1, lib, config, custom).
    A VM-ben második optikai meghajtóként csatold a Windows ISO mellé:
      - a Windows Setup a meghajtók gyökerében keresi az autounattend.xml-t,
      - a bootstrap minden meghajtón keresi a windows-setup\setup.ps1-et (pendrive-os mód),
        így a HELYI, még fel sem töltött változataidat teszteled, GitHub nélkül.
    Csak beépített Windows komponenst használ (IMAPI2), semmit nem kell telepíteni.

.PARAMETER UnattendXml
    A generátorral készített autounattend.xml. Alapértelmezés: a repó gyökerében lévő.

.PARAMETER OutFile
    A kimeneti ISO. Alapértelmezés: WinSetup-test.iso a repó gyökerében.

.PARAMETER UnattendOnly
    Csak az autounattend.xml kerül az ISO-ra (a bootstrap ilyenkor a GitHubról töltene).

.PARAMETER PayloadRoot
    Kész személyre szabás mappája (benne autounattend.xml és windows-setup), ahogy a
    konfigurátor a pendrive-ra tenné. A konfigurátor "Teszt Hyper-V-ben" gombja adja meg; ilyenkor
    a repó helyett ez kerül az ISO-ra.

.EXAMPLE
    .\tools\New-TestIso.ps1 -UnattendXml "$env:USERPROFILE\Downloads\autounattend.xml"
#>
[CmdletBinding()]
param(
    [string]$UnattendXml,
    [string]$OutFile,
    [switch]$UnattendOnly,
    [string]$PayloadRoot
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ($PayloadRoot) { $UnattendXml = Join-Path $PayloadRoot 'autounattend.xml' }
if (-not $UnattendXml) { $UnattendXml = Join-Path $root 'autounattend.xml' }
if (-not $OutFile) { $OutFile = Join-Path $root 'WinSetup-test.iso' }
$OutFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutFile)

if (-not (Test-Path $UnattendXml)) {
    throw "Nincs meg az autounattend.xml: $UnattendXml  (add meg az utvonalat: -UnattendXml)"
}
[void][xml](Get-Content -Path $UnattendXml -Raw)   # érvényes XML-e

$stage = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-iso-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
try {
    Copy-Item -Path $UnattendXml -Destination (Join-Path $stage 'autounattend.xml')
    if ($PayloadRoot) {
        $ws = Join-Path $PayloadRoot 'windows-setup'
        if (-not (Test-Path $ws)) { throw "Nincs windows-setup mappa itt: $PayloadRoot" }
        Copy-Item -Path $ws -Destination $stage -Recurse
    } elseif (-not $UnattendOnly) {
        $dst = Join-Path $stage 'windows-setup'
        New-Item -ItemType Directory -Path $dst | Out-Null
        foreach ($item in 'setup.ps1', 'bootstrap.ps1', 'start.bat', 'lib', 'config', 'custom', 'userfiles') {
            $src = Join-Path $root $item
            if (Test-Path $src) { Copy-Item -Path $src -Destination $dst -Recurse }
        }
    }

    if (-not ('WinSetupIsoWriter' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
public static class WinSetupIsoWriter {
    public static void Write(string path, object stream, int blockSize, int totalBlocks) {
        IStream input = stream as IStream;
        if (input == null) { throw new ArgumentException("Az ImageStream nem IStream."); }
        byte[] buffer = new byte[blockSize];
        IntPtr read = Marshal.AllocHGlobal(4);
        try {
            using (FileStream output = File.Create(path)) {
                while (totalBlocks-- > 0) {
                    input.Read(buffer, blockSize, read);
                    int n = Marshal.ReadInt32(read);
                    if (n <= 0) { break; }
                    output.Write(buffer, 0, n);
                }
            }
        } finally {
            Marshal.FreeHGlobal(read);
        }
    }
}
'@
    }

    $fsi = New-Object -ComObject IMAPI2FS.MsftFileSystemImage
    $fsi.ChooseImageDefaultsForMediaType(2)   # CD-R méret bőven elég
    $fsi.FileSystemsToCreate = 3              # ISO9660 + Joliet (hosszú fájlnevek)
    $fsi.VolumeName = 'WINSETUP'
    $fsi.Root.AddTree($stage, $false)
    $image = $fsi.CreateResultImage()
    if (Test-Path $OutFile) { Remove-Item $OutFile -Force }
    [WinSetupIsoWriter]::Write($OutFile, $image.ImageStream, $image.BlockSize, $image.TotalBlocks)

    $kb = [math]::Round((Get-Item $OutFile).Length / 1KB)
    $mode = 'pendrive-os mod (helyi windows-setup mappaval)'
    if ($UnattendOnly) { $mode = 'csak autounattend.xml (a bootstrap GitHubrol toltene)' }
    if ($PayloadRoot) { $mode = 'a konfigurator beallitasaival' }
    Write-Host "Kesz: $OutFile ($kb KB) - $mode" -ForegroundColor Green
} finally {
    Remove-Item -Path $stage -Recurse -Force -ErrorAction SilentlyContinue
}
