<#
.SYNOPSIS
    Elindítja a WinSetupot friss Windowson.

.DESCRIPTION
    1. Ha bármelyik meghajtón (pl. a telepítő pendrive-on) van windows-setup\setup.ps1,
       azt használja.
    2. Különben letölti a repót a GitHubról a %ProgramData%\WinSetup\repo mappába.
    Ezután futtatja a setup.ps1-et.

    Az autounattend.xml "FirstLogon" scriptjébe ennek a fájlnak a TELJES tartalmát
    másold be (lásd docs\autounattend.md). Már telepített gépen:
        irm https://raw.githubusercontent.com/miki549/windows-setup/main/bootstrap.ps1 | iex
#>
param(
    [string]$Repo = 'miki549/windows-setup',   # <- a saját repód
    [string]$Ref  = 'main'                     # ág vagy tag
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$work = Join-Path $env:ProgramData 'WinSetup'
$repoDir = Join-Path $work 'repo'
New-Item -ItemType Directory -Path $work -Force | Out-Null
Start-Transcript -Path (Join-Path $work 'bootstrap.log') -Append | Out-Null

try {
    # --- 1) Helyi példány (pendrive) --------------------------------------
    $setup = $null
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if (-not $d.IsReady) { continue }
        $candidate = Join-Path $d.RootDirectory.FullName 'windows-setup\setup.ps1'
        if (Test-Path $candidate) { $setup = $candidate; break }
    }

    # --- 2) Letöltés GitHubról ---------------------------------------------
    if ($setup) {
        Write-Host "Helyi setup: $setup"
    } else {
        $zipUrl = "https://github.com/$Repo/archive/$Ref.zip"
        $zip = Join-Path $work 'repo.zip'
        $ok = $false
        for ($i = 1; $i -le 60; $i++) {     # max ~10 perc várakozás a hálózatra
            try {
                Invoke-WebRequest -Uri $zipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 120
                $ok = $true; break
            } catch {
                Write-Host "Letoltes sikertelen ($i/60): $($_.Exception.Message) - varok 10 mp-et..."
                Start-Sleep -Seconds 10
            }
        }
        if (-not $ok) { throw "Nem sikerult letolteni: $zipUrl" }

        $tmp = Join-Path $work 'repo-tmp'
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        Expand-Archive -Path $zip -DestinationPath $tmp -Force
        $top = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1   # pl. windows-setup-main
        if (Test-Path $repoDir) { Remove-Item $repoDir -Recurse -Force }
        Move-Item -Path $top.FullName -Destination $repoDir
        Remove-Item $tmp, $zip -Recurse -Force -ErrorAction SilentlyContinue
        $setup = Join-Path $repoDir 'setup.ps1'
    }

    # --- 3) Futtatás --------------------------------------------------------
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $setup
} catch {
    Write-Host "BOOTSTRAP HIBA: $($_.Exception.Message)" -ForegroundColor Red
    Start-Sleep -Seconds 30
} finally {
    Stop-Transcript | Out-Null
}
