<#
.SYNOPSIS
    A Hyper-V teszt VM naplóinak kimásolása a gépedre (a _local\vmlogs mappába).

.DESCRIPTION
    Leállítja a VM-et, a lemezét CSAK OLVASHATÓAN csatolja a gépedhez, kimásolja a naplókat,
    majd leválasztja. A VM-ben semmit nem kell hozzá csinálni.
    Kimásolja:
      - C:\ProgramData\WinSetup: setup.log, bootstrap.log, Win11Debloat.log, state.json, summary.txt
      - C:\Windows\Setup\Scripts\*.log (a válaszfájl lépései)
      - az asztali setup_*.txt fájlokat
      - a Windows Setup naplóit (Panther) és az Office telepítő naplóit

    Rendszergazdaként futtasd:
        powershell -ExecutionPolicy Bypass -File .\tools\Get-HyperVTestLogs.ps1
#>
[CmdletBinding()]
param(
    [string]$Name = 'WinSetup-test',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Rendszergazdakent futtasd: jobb klikk a PowerShellen -> Futtatas rendszergazdakent.' }
Import-Module Hyper-V

$vm = Get-VM -Name $Name
if ($vm.State -ne 'Off') {
    Write-Host "A '$Name' VM leallitasa (szabalyos leallitas)..." -ForegroundColor Cyan
    Stop-VM -VM $vm -Force
}
if (-not $OutDir) { $OutDir = Join-Path $root ('_local\vmlogs\' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null

# Az aktuális lemez (ellenőrzőpont után ez a különbséglemez, .avhdx)
$disk = (Get-VMHardDiskDrive -VM $vm | Select-Object -First 1).Path
$mounted = Mount-VHD -Path $disk -ReadOnly -Passthru
try {
    Start-Sleep -Seconds 2
    $part = Get-Partition -DiskNumber $mounted.DiskNumber | Where-Object { $_.Type -eq 'Basic' } |
        Sort-Object Size -Descending | Select-Object -First 1
    if (-not $part) { throw 'Nem talalom a Windows particiot a VM lemezen.' }
    if (-not $part.DriveLetter -or $part.DriveLetter -eq [char]0) {
        $part | Add-PartitionAccessPath -AssignDriveLetter
        Start-Sleep -Seconds 1
        $part = Get-Partition -DiskNumber $mounted.DiskNumber -PartitionNumber $part.PartitionNumber
    }
    $win = "$($part.DriveLetter):"
    if (-not (Test-Path "$win\Windows")) { throw "A $win meghajto nem olvashato (titkositott?)." }

    function Copy-Logs([string]$Pattern, [string]$Sub) {
        $dst = Join-Path $OutDir $Sub
        $files = @(Get-ChildItem -Path $Pattern -File -ErrorAction SilentlyContinue)
        if ($files.Count -eq 0) { return }
        New-Item -ItemType Directory -Path $dst -Force | Out-Null
        foreach ($f in $files) { Copy-Item -LiteralPath $f.FullName -Destination $dst -Force }
        Write-Host ("  {0,-12} {1} fajl" -f $Sub, $files.Count)
    }
    Write-Host "Naplok masolasa ide: $OutDir" -ForegroundColor Cyan
    foreach ($ext in '*.log', '*.json', '*.txt') { Copy-Logs "$win\ProgramData\WinSetup\$ext" 'WinSetup' }
    Copy-Logs "$win\Windows\Setup\Scripts\*.log" 'Scripts'
    Copy-Logs "$win\Users\*\Desktop\setup_*.txt" 'Asztal'
    Copy-Logs "$win\Windows\Panther\setupact.log" 'Panther'
    Copy-Logs "$win\Windows\Panther\UnattendGC\setupact.log" 'Panther\UnattendGC'
    Copy-Logs "$win\Users\*\AppData\Local\Temp\*-????????-????.log" 'Office'
    Copy-Logs "$win\Windows\Temp\*-????????-????.log" 'Office\Windows-Temp'
} finally {
    Dismount-VHD -Path $disk
}
Write-Host "Kesz: $OutDir" -ForegroundColor Green
