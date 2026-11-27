<#
.SYNOPSIS
    Elindítja a WinSetupot friss Windowson.

.DESCRIPTION
    1. Ha bármelyik meghajtón (pl. a telepítő pendrive-on) van windows-setup\setup.ps1,
       azt használja.
    2. Különben letölti a repót a GitHubról a %ProgramData%\WinSetup\repo mappába.
    3. A setup.ps1-et KÜLÖN, LÁTHATÓ ablakban indítja (színes napló), ami a végén
       nyitva marad. A bootstrap nem vár rá, így a hívó (pl. a generátor FirstLogon
       scriptje) a saját lépéseit is befejezheti.
    Ha hiba van, megnyitja a naplóját a Jegyzettömbben.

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
$logFile = Join-Path $work 'bootstrap.log'
New-Item -ItemType Directory -Path $work -Force | Out-Null

function Write-BootstrapLog([string]$Message) {
    $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    Write-Host $line
    Add-Content -Path $logFile -Value $line -Encoding UTF8
}

try {
    Write-BootstrapLog 'Bootstrap indul'

    # --- 1) Helyi példány (pendrive / teszt ISO) -----------------------------
    $setup = $null
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if (-not $d.IsReady) { continue }
        $candidate = Join-Path $d.RootDirectory.FullName 'windows-setup\setup.ps1'
        if (Test-Path $candidate) { $setup = $candidate; break }
    }

    # --- 2) Letöltés GitHubról -------------------------------------------------
    if ($setup) {
        Write-BootstrapLog "Helyi setup: $setup"
    } else {
        $zipUrl = "https://github.com/$Repo/archive/$Ref.zip"
        $zip = Join-Path $work 'repo.zip'
        $ok = $false
        for ($i = 1; $i -le 60; $i++) {     # max ~10 perc várakozás a hálózatra
            try {
                Invoke-WebRequest -Uri $zipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 120
                $ok = $true; break
            } catch {
                Write-BootstrapLog "Letoltes sikertelen ($i/60): $($_.Exception.Message) - varok 10 mp-et..."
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
        Write-BootstrapLog "Letoltve: $setup"
    }

    # --- 3) Indítás saját, látható ablakban -------------------------------------
    # -NoExit: a végén (vagy hibánál) nyitva marad, látszik az összefoglaló
    $argList = @('-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$setup`"")
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argList -WindowStyle Normal
    Write-BootstrapLog 'Setup elinditva kulon ablakban.'
} catch {
    Write-BootstrapLog "BOOTSTRAP HIBA: $($_.Exception.Message)"
    Start-Process -FilePath 'notepad.exe' -ArgumentList "`"$logFile`""
}

