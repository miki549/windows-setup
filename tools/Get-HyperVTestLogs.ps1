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
      - ELLENŐRZÉSHEZ: a registry hive-okat (SYSTEM, SOFTWARE, a felhasználók NTUSER.DAT-ja),
        az eseménynaplókat (Setup, Windows Update, System, Application), a VM-ben használt
        config fájlokat (setup.psd1, debloat.json, office.xml) és mappalistákat (repók,
        VS Code bővítmények, programok, Indítópult). Jelszót, kulcsot nem másol ki (a .ssh
        mappának és a Tailscale kulcsnak csak a fájlneveit / meglétét írja ki).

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
    Copy-Logs "$win\ProgramData\WinSetup\layout\*" 'Layout'
    # A Start menü állapota (rögzítések, a házirend alkalmazásának nyoma)
    $smh = 'AppData\Local\Packages\Microsoft.Windows.StartMenuExperienceHost_cw5n1h2txyewy'
    Copy-Logs "$win\Users\*\$smh\LocalState\*" 'StartMenu\LocalState'
    Copy-Logs "$win\Users\*\$smh\Settings\*" 'StartMenu\Settings'

    # --- Ellenőrzéshez: registry, eseménynaplók, config, mappalisták ---------------
    Write-Host 'Ellenorzeshez: registry, esemenynaplok, mappalistak...' -ForegroundColor Cyan
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $reg = Join-Path $OutDir 'Registry'
    New-Item -ItemType Directory -Path $reg -Force | Out-Null
    foreach ($f in @(Get-ChildItem -Path "$win\Windows\System32\config" -File -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -in @('SYSTEM', 'SOFTWARE') -or $_.Name -like 'SYSTEM.LOG*' -or $_.Name -like 'SOFTWARE.LOG*' })) {
        Copy-Item -LiteralPath $f.FullName -Destination $reg -Force
    }
    $profiles = @(Get-ChildItem -Path "$win\Users" -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notin @('Default', 'Default User', 'Public', 'All Users') -and (Test-Path -LiteralPath (Join-Path $_.FullName 'NTUSER.DAT')) })
    foreach ($u in $profiles) {
        $ud = Join-Path $reg ('user-' + $u.Name)
        New-Item -ItemType Directory -Path $ud -Force | Out-Null
        foreach ($f in @(Get-ChildItem -LiteralPath $u.FullName -File -Force -Filter 'NTUSER.DAT*' -ErrorAction SilentlyContinue)) {
            Copy-Item -LiteralPath $f.FullName -Destination $ud -Force
        }
    }
    Write-Host ("  {0,-12} SYSTEM, SOFTWARE + {1} felhasznalo" -f 'Registry', $profiles.Count)

    $ev = Join-Path $OutDir 'Events'
    New-Item -ItemType Directory -Path $ev -Force | Out-Null
    foreach ($n in 'Setup.evtx', 'Microsoft-Windows-WindowsUpdateClient%4Operational.evtx', 'System.evtx', 'Application.evtx') {
        $src = Join-Path "$win\Windows\System32\winevt\Logs" $n
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $ev -Force }
    }
    Copy-Logs "$win\Windows\SoftwareDistribution\ReportingEvents.log" 'Events'

    $cfgOut = Join-Path $OutDir 'Config'
    foreach ($n in 'setup.psd1', 'debloat.json', 'office.xml') {
        $src = Join-Path "$win\ProgramData\WinSetup\repo\config" $n
        if (Test-Path -LiteralPath $src) {
            New-Item -ItemType Directory -Path $cfgOut -Force | Out-Null
            Copy-Item -LiteralPath $src -Destination $cfgOut -Force
        }
    }

    # Mappalisták (csak nevek és méretek)
    function Add-Listing($Sb, [string]$Path, [string]$Title) {
        [void]$Sb.AppendLine("=== $Title  ($Path)")
        if (-not (Test-Path -LiteralPath $Path)) { [void]$Sb.AppendLine('(nincs ilyen mappa)'); return }
        foreach ($c in @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($c.PSIsContainer) {
                $mark = if (Test-Path -LiteralPath (Join-Path $c.FullName '.git')) { '[D,git]' } else { '[D]' }
                [void]$Sb.AppendLine(('{0,-10} {1}' -f $mark, $c.Name))
            } else {
                [void]$Sb.AppendLine(('{0,-10} {1}' -f $c.Length, $c.Name))
            }
        }
    }
    $sb = New-Object System.Text.StringBuilder
    Add-Listing $sb "$win\Program Files" 'Program Files'
    Add-Listing $sb "$win\Program Files (x86)" 'Program Files (x86)'
    Add-Listing $sb "$win\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp" 'Kozos Inditopult'
    Add-Listing $sb "$win\ProgramData\WinSetup\repo\config" 'WinSetup config (a VM-ben)'
    Add-Listing $sb "$win\ProgramData\WinSetup\repo\custom" 'WinSetup custom (a VM-ben)'
    foreach ($u in $profiles) {
        $h = $u.FullName
        Add-Listing $sb (Join-Path $h 'repositories') "$($u.Name): repositories"
        Add-Listing $sb (Join-Path $h '.vscode\extensions') "$($u.Name): VS Code bovitmenyek"
        Add-Listing $sb (Join-Path $h '.ssh') "$($u.Name): .ssh (csak fajlnevek)"
        Add-Listing $sb (Join-Path $h 'AppData\Local\Programs') "$($u.Name): AppData\Local\Programs"
        Add-Listing $sb (Join-Path $h 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup') "$($u.Name): Inditopult"
        Add-Listing $sb (Join-Path $h 'Desktop') "$($u.Name): Asztal"
        $gc = Join-Path $h '.gitconfig'
        [void]$sb.AppendLine("=== $($u.Name): .gitconfig")
        if (Test-Path -LiteralPath $gc) { [void]$sb.AppendLine((Get-Content -LiteralPath $gc -Raw)) } else { [void]$sb.AppendLine('(nincs)') }
    }
    [IO.File]::WriteAllText((Join-Path $OutDir 'mappalistak.txt'), $sb.ToString(), $utf8)
    Write-Host ("  {0,-12} mappalistak.txt" -f 'Listak')
} finally {
    Dismount-VHD -Path $disk
}
Write-Host "Kesz: $OutDir" -ForegroundColor Green
