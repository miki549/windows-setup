<#
.SYNOPSIS
    Ellenőrzi, hogy a setup által használt letöltési linkek még élnek-e.

.DESCRIPTION
    - Az NVIDIA app hivatalos oldaláról ki tudja-e olvasni az aktuális telepítő linkjét
      (ha az NVIDIA átalakítja az oldalt, ez jelez először).
    - A config\setup.psd1-ben lévő URL-ek (tartalék NVIDIA, telepítők, nyomtató driver,
      háttérkép) elérhetők-e.
    Hibánál 1-es kóddal lép ki.
#>
[CmdletBinding()]
param([string]$SetupConfigPath)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
if (-not $SetupConfigPath) { $SetupConfigPath = Join-Path $root 'config\setup.psd1' }
Import-Module (Join-Path $root 'lib\WinSetup.psm1') -Force
$cfg = Import-PowerShellDataFile -Path $SetupConfigPath
$failed = 0

function Test-Url([string]$Name, [string]$Url, [switch]$Required) {
    if (-not $Url) { Write-Host ("  {0,-22} (nincs megadva)" -f $Name) -ForegroundColor DarkGray; return }
    $ok = $false
    try {
        $r = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 60 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
        $ok = ($r.StatusCode -ge 200 -and $r.StatusCode -lt 400)
    } catch {
        # Néhány szerver nem szereti a HEAD-et: első bájt GET-tel
        try {
            $r = Invoke-WebRequest -Uri $Url -Headers @{ Range = 'bytes=0-0' } -UseBasicParsing -TimeoutSec 60 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
            $ok = ($r.StatusCode -ge 200 -and $r.StatusCode -lt 400)
        } catch { $ok = $false }
    }
    if ($ok) {
        Write-Host ("  {0,-22} OK    {1}" -f $Name, $Url) -ForegroundColor Green
    } else {
        Write-Host ("  {0,-22} HIBA  {1}" -f $Name, $Url) -ForegroundColor Red
        if ($Required) { $script:failed++ }
    }
}

Write-Host 'NVIDIA app link kiolvasasa:'
$nv = $null
try { $nv = Resolve-NvidiaAppUrl -PageUrl $cfg.NvidiaApp.PageUrl } catch { Write-Host "  hiba: $($_.Exception.Message)" -ForegroundColor Red }
if ($nv) {
    Test-Url 'NVIDIA app (aktualis)' $nv -Required
} else {
    Write-Host '  Nem talaltam linket az oldalon - a setup a tartalekot fogja hasznalni.' -ForegroundColor Red
    $failed++
}

Write-Host 'Config URL-ek:'
Test-Url 'NVIDIA tartalek' $cfg.NvidiaApp.FallbackUrl
foreach ($i in $cfg.Installers) { Test-Url $i.Name $i.Url -Required; Test-Url "$($i.Name) tanusitvany" $i.TrustCertUrl -Required }
foreach ($p in $cfg.Printers) { Test-Url "$($p.Name) driver" $p.DriverZipUrl -Required }
foreach ($m in $cfg.ManualInstallers) { Test-Url $m.Name $m.Url }
Test-Url 'Hatterkep' $cfg.Wallpaper.Url
Test-Url 'Office Deployment Tool' $cfg.Office.OdtUrl -Required

if ($failed -gt 0) { Write-Host "$failed hiba." -ForegroundColor Red; exit 1 }
Write-Host 'OK' -ForegroundColor Green
