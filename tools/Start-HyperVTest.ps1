<#
.SYNOPSIS
    Egy paranccsal az egész tesztkör Hyper-V-ben: ISO újraépítése, teszt VM létrehozása
    vagy visszaállítása üresre, indítás.

.DESCRIPTION
    1. Ha a Hyper-V még nincs bekapcsolva, bekapcsolja. Ehhez EGYSZER újra kell indítani a
       gépet, utána futtasd újra ezt a scriptet.
    2. Újraépíti a WinSetup-test.iso-t (tools\New-TestIso.ps1), így mindig a legfrissebb
       helyi fájljaidat teszteled (GitHub nélkül).
    3. Ha még nincs teszt VM, létrehozza úgy, mint egy mai valódi Windows 11-es gép:
       2. generációs (UEFI), Secure Boot, TPM 2.0, 4 mag, 4 GB RAM, 50 GB lemez, internet a
       "Default Switch"-en keresztül. Utána készít egy "0 - Ures" ellenőrzőpontot.
       Ha már van, kikapcsolja és visszaállítja a "0 - Ures" ellenőrzőpontra (üres lemez).
    4. Megnyitja a VM képernyőjét, és elindítja. A "Press any key to boot from CD or DVD"
       feliratnál kattints a VM ablakába, és nyomj meg egy billentyűt.

    Rendszergazdaként futtasd:
        powershell -ExecutionPolicy Bypass -File .\tools\Start-HyperVTest.ps1

.PARAMETER WindowsIso
    A Windows 11 telepítő ISO. Alapértelmezés: a Letöltések mappa legújabb Win11*.iso fájlja.

.PARAMETER Recreate
    A meglévő teszt VM-et a lemezével és az ellenőrzőpontjaival együtt TÖRLI, és újat hoz létre.

.PARAMETER SkipIso
    Nem építi újra a teszt ISO-t (a meglévőt használja).

.PARAMETER NoStart
    Csak előkészít (ISO, VM, visszaállítás), de nem indítja el.

.PARAMETER PayloadRoot
    A teszt ISO a repó helyett ebből a kész személyre szabásból készül (autounattend.xml +
    windows-setup). A konfigurátor "Teszt Hyper-V-ben" gombja adja meg.
#>
[CmdletBinding()]
param(
    [string]$WindowsIso,
    [string]$Name = 'WinSetup-test',
    [int]$CpuCount = 4,
    [long]$MemoryBytes = 4GB,
    [long]$DiskBytes = 50GB,
    [switch]$Recreate,
    [switch]$SkipIso,
    [switch]$NoStart,
    [string]$PayloadRoot
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$testIso = Join-Path $root 'WinSetup-test.iso'
$checkpointName = '0 - Ures'

function Write-Step([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }

# --- Rendszergazda + Hyper-V -------------------------------------------------
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Rendszergazdakent futtasd: jobb klikk a PowerShellen -> Futtatas rendszergazdakent.' }

$feature = Get-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Hyper-V-All' -ErrorAction SilentlyContinue
if (-not $feature) { throw 'Ezen a Windows kiadason nincs Hyper-V (Home?). Pro, Enterprise vagy Education kell.' }
if ($feature.State -eq 'EnablePending') {
    Write-Host 'A Hyper-V be van kapcsolva, de a gep meg nem indult ujra. Inditsd ujra, aztan futtasd ujra ezt a scriptet.' -ForegroundColor Yellow
    exit 0
}
if ($feature.State -ne 'Enabled') {
    Write-Step 'Hyper-V bekapcsolasa (egyszeri)...'
    Enable-WindowsOptionalFeature -Online -FeatureName 'Microsoft-Hyper-V-All' -All -NoRestart | Out-Null
    Write-Host ''
    Write-Host 'A Hyper-V bekapcsolva. Inditsd ujra a gepet, utana futtasd ujra ezt a scriptet.' -ForegroundColor Yellow
    exit 0
}
Import-Module Hyper-V

# --- Windows ISO ---------------------------------------------------------------
if (-not $WindowsIso) {
    $downloads = $null
    try { $downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch { }
    if (-not $downloads) { $downloads = Join-Path $env:USERPROFILE 'Downloads' }
    $WindowsIso = Get-ChildItem -Path $downloads -Filter 'Win11*.iso' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (-not $WindowsIso -or -not (Test-Path $WindowsIso)) { throw 'Nem talalom a Windows 11 ISO-t. Add meg: -WindowsIso <utvonal>' }
Write-Step "Windows ISO: $WindowsIso"

# --- Meglévő VM: kikapcsolás / törlés ----------------------------------------
$vm = Get-VM -Name $Name -ErrorAction SilentlyContinue
if ($vm -and $vm.State -ne 'Off') {
    Write-Step "A '$Name' VM kikapcsolasa..."
    Stop-VM -VM $vm -TurnOff -Force
}
if ($vm -and $Recreate) {
    Write-Step "A regi '$Name' VM torlese (lemezzel es ellenorzopontokkal)..."
    $vmFolder = Join-Path (Get-VMHost).VirtualMachinePath $Name
    Remove-VM -VM $vm -Force
    if (Test-Path $vmFolder) { Remove-Item -LiteralPath $vmFolder -Recurse -Force }
    $vm = $null
}

# --- Teszt ISO újraépítése (kikapcsolt VM mellett, így nincs zárolva) ----------
if (-not $SkipIso) {
    Write-Step 'Teszt ISO ujraepitese...'
    $isoArgs = @{ OutFile = $testIso }
    if ($PayloadRoot) { $isoArgs.PayloadRoot = $PayloadRoot }
    & (Join-Path $PSScriptRoot 'New-TestIso.ps1') @isoArgs
}
if (-not (Test-Path $testIso)) { throw "Nincs meg a teszt ISO: $testIso" }

# --- Létrehozás vagy visszaállítás --------------------------------------------
if (-not $vm) {
    Write-Step "Uj teszt VM: $Name (UEFI, Secure Boot, TPM 2.0, $CpuCount mag, $([math]::Round($MemoryBytes / 1GB)) GB RAM, $([math]::Round($DiskBytes / 1GB)) GB lemez)"
    $vmRoot = (Get-VMHost).VirtualMachinePath
    $vhd = Join-Path $vmRoot "$Name\Virtual Hard Disks\$Name.vhdx"
    if (Test-Path $vhd) { throw "Mar letezik a lemez: $vhd (hasznald a -Recreate kapcsolot)" }
    New-Item -ItemType Directory -Path (Split-Path -Parent $vhd) -Force | Out-Null
    $newVm = @{ Name = $Name; Generation = 2; MemoryStartupBytes = $MemoryBytes; Path = $vmRoot; NewVHDPath = $vhd; NewVHDSizeBytes = $DiskBytes }
    $switch = Get-VMSwitch -Name 'Default Switch' -ErrorAction SilentlyContinue
    if ($switch) { $newVm.SwitchName = $switch.Name }
    else { Write-Host 'FIGYELEM: nincs "Default Switch", a VM-nek nem lesz internete.' -ForegroundColor Yellow }
    $vm = New-VM @newVm
    Set-VM -VM $vm -ProcessorCount $CpuCount -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Standard -AutomaticStopAction TurnOff
    Set-VMFirmware -VM $vm -EnableSecureBoot On -SecureBootTemplate 'MicrosoftWindows'
    Set-VMKeyProtector -VM $vm -NewLocalKeyProtector
    Enable-VMTPM -VM $vm
    try { Set-VMVideo -VM $vm -ResolutionType Single -HorizontalResolution 1600 -VerticalResolution 900 } catch { }
    Add-VMDvdDrive -VM $vm -Path $WindowsIso
    Add-VMDvdDrive -VM $vm -Path $testIso
    $winDvd = Get-VMDvdDrive -VM $vm | Where-Object { $_.Path -eq $WindowsIso } | Select-Object -First 1
    Set-VMFirmware -VM $vm -FirstBootDevice $winDvd
    Write-Step "Ellenorzopont: '$checkpointName'"
    Checkpoint-VM -VM $vm -SnapshotName $checkpointName
} else {
    $cp = Get-VMSnapshot -VM $vm -Name $checkpointName -ErrorAction SilentlyContinue
    if (-not $cp) { throw "Nincs '$checkpointName' ellenorzopont a '$Name' VM-en. Hasznald a -Recreate kapcsolot." }
    Write-Step "Visszaallitas a '$checkpointName' ellenorzopontra (ures lemez)..."
    Restore-VMSnapshot -VMSnapshot $cp -Confirm:$false
}

# Olvasási jog a VM saját fiókjának az ISO-kra. Az újraépített teszt ISO új fájl, így a Hyper-V
# által korábban adott jog elveszett volna, és a VM nem tudná megnyitni.
$vmAccount = 'NT VIRTUAL MACHINE\{0}' -f $vm.Id
foreach ($iso in @($WindowsIso, $testIso)) {
    & icacls.exe $iso /grant "$($vmAccount):(R)" | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-Host "FIGYELEM: nem sikerult olvasasi jogot adni a VM-nek: $iso" -ForegroundColor Yellow }
}
# Ha egy korábbi futás kivette volna a teszt ISO-t, visszatesszük
$hasTestIso = @(Get-VMDvdDrive -VM $vm | Where-Object { $_.Path -and ((Split-Path -Leaf $_.Path) -eq (Split-Path -Leaf $testIso)) }).Count -gt 0
if (-not $hasTestIso) {
    $empty = Get-VMDvdDrive -VM $vm | Where-Object { -not $_.Path } | Select-Object -First 1
    if ($empty) { Set-VMDvdDrive -VMName $vm.Name -ControllerNumber $empty.ControllerNumber -ControllerLocation $empty.ControllerLocation -Path $testIso }
    else { Add-VMDvdDrive -VM $vm -Path $testIso }
}

if ($NoStart) { Write-Host 'Kesz (nem inditottam el: -NoStart).' -ForegroundColor Green; exit 0 }

# --- Indítás + képernyő --------------------------------------------------------
Write-Step 'A VM kepernyojenek megnyitasa es inditas...'
Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\vmconnect.exe') -ArgumentList 'localhost', "`"$Name`""
Start-Sleep -Seconds 3
Start-VM -VM $vm
Write-Host ''
Write-Host 'GYORSAN: kattints a VM ablakaba, es nyomj meg egy billentyut a "Press any key to boot from CD or DVD" feliratnal!' -ForegroundColor Yellow
Write-Host 'Ha lemaradtal rola: a VM ablakaban Muvelet -> Alaphelyzetbe allitas (Ctrl+R), es probald ujra.' -ForegroundColor Yellow
Write-Host 'A teszt utan a naplok: powershell -ExecutionPolicy Bypass -File .\tools\Get-HyperVTestLogs.ps1' -ForegroundColor Green
