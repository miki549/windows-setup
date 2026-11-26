<#
.SYNOPSIS
    Ellenőrzi, hogy a config\debloat.json működik-e egy adott Win11Debloat verzióval.

.DESCRIPTION
    Letölti a megadott Win11Debloat kiadást, és összeveti vele a configot:
      - a config formátumverziója egyezik-e azzal, amit a script vár,
      - minden tweak neve létezik-e (az ismeretlent a Win11Debloat SZÓ NÉLKÜL kihagyja!),
      - minden app ID támogatott-e,
      - a Deployment beállításokat ismeri-e még.
    Kiírja azt is, milyen tweakek érhetők el, amik nincsenek a configodban.

    Hibánál 1-es kóddal lép ki (CI-ban így piros lesz a futás).

.PARAMETER Tag
    Win11Debloat kiadás, pl. '2026.10.30'. Alapértelmezés: a config\setup.psd1-ben rögzített.
    'latest' = a legfrissebb kiadás; ilyenkor kiírja a setup.psd1-be beírandó Tag/Sha256 értéket.

.EXAMPLE
    .\tools\Test-DebloatConfig.ps1
    .\tools\Test-DebloatConfig.ps1 -Tag latest
#>
[CmdletBinding()]
param(
    [string]$Tag,
    [string]$ConfigPath,
    [string]$SetupConfigPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $PSScriptRoot
if (-not $SetupConfigPath) { $SetupConfigPath = Join-Path $root 'config\setup.psd1' }
$setupCfg = Import-PowerShellDataFile -Path $SetupConfigPath
if (-not $ConfigPath) { $ConfigPath = Join-Path $root $setupCfg.Debloat.Config }

$pinnedTag = $setupCfg.Debloat.Tag
$pinnedHash = $setupCfg.Debloat.Sha256
if (-not $Tag) { $Tag = $pinnedTag }
if ($Tag -eq 'latest') {
    $headers = @{ 'User-Agent' = 'WinSetup-check' }
    if ($env:GITHUB_TOKEN) { $headers.Authorization = "Bearer $env:GITHUB_TOKEN" }
    $Tag = (Invoke-RestMethod -Uri 'https://api.github.com/repos/Raphire/Win11Debloat/releases/latest' -Headers $headers).tag_name
    Write-Host "Legfrissebb Win11Debloat kiadas: $Tag"
}

function Read-Json([string]$Path) {
    return (Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# --- Letöltés + hash -----------------------------------------------------------
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("w11d-check-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp -Force | Out-Null
try {
    $zip = Join-Path $tmp 'Win11Debloat.zip'
    Invoke-WebRequest -Uri "https://github.com/Raphire/Win11Debloat/releases/download/$Tag/Win11Debloat.zip" -OutFile $zip -UseBasicParsing
    $hash = (Get-FileHash -Path $zip -Algorithm SHA256).Hash

    $errors = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]

    if ($Tag -eq $pinnedTag -and $hash -ne $pinnedHash) {
        $errors.Add("A $Tag kiadas hash-e nem egyezik a setup.psd1-ben rogzitettel! Rogzitett: $pinnedHash, letoltott: $hash")
    }

    Expand-Archive -Path $zip -DestinationPath (Join-Path $tmp 'x') -Force
    $main = Get-ChildItem -Path (Join-Path $tmp 'x') -Recurse -Filter 'Win11Debloat.ps1' | Select-Object -First 1
    if (-not $main) { throw 'Win11Debloat.ps1 nem talalhato a csomagban.' }
    $w = $main.DirectoryName

    $features = (Read-Json (Join-Path $w 'Config\Features.json')).Features
    $featureIds = @($features | ForEach-Object { $_.FeatureId })
    $labels = (Read-Json (Join-Path $w 'Config\Languages\en-US\Features.json')).Features
    $appIds = @((Read-Json (Join-Path $w 'Config\Apps.json')).Apps | ForEach-Object { $_.AppId } | ForEach-Object { $_ })
    $mainText = Get-Content -Path $main.FullName -Raw
    $importText = ''
    $importFile = Get-ChildItem -Path $w -Recurse -Filter 'Import-ConfigToParams.ps1' | Select-Object -First 1
    if ($importFile) { $importText = Get-Content -Path $importFile.FullName -Raw }

    $cfg = Read-Json $ConfigPath

    # --- Formátumverzió ----------------------------------------------------
    $m = [regex]::Match($mainText, "Import-ConfigToParams[^\r\n]*-ExpectedVersion\s+'([^']+)'")
    if ($m.Success) {
        if ("$($cfg.Version)" -ne $m.Groups[1].Value) {
            $errors.Add("Config formatumverzio: '$($cfg.Version)', a script ezt varja: '$($m.Groups[1].Value)'")
        }
    } else {
        $warnings.Add('Nem talalom, milyen config verziot var a script (megvaltozott a kod?) - nezd at kezzel.')
    }

    # --- Tweakek -------------------------------------------------------------
    $usedTweaks = @()
    foreach ($t in @($cfg.Tweaks)) {
        if (-not $t.Name) { continue }
        $usedTweaks += $t.Name
        if ($featureIds -notcontains $t.Name) {
            $errors.Add("Ismeretlen tweak (a Win11Debloat szo nelkul kihagyna): $($t.Name)")
        }
    }

    # --- Appok ---------------------------------------------------------------
    foreach ($a in @($cfg.Apps)) {
        if ($appIds -notcontains $a) { $errors.Add("Nem tamogatott app ID (kihagyna): $a") }
    }

    # --- Deployment ----------------------------------------------------------
    foreach ($d in @($cfg.Deployment)) {
        if ($importText -and $importText -notmatch [regex]::Escape("'$($d.Name)'")) {
            $warnings.Add("A Deployment beallitast mar nem ismeri fel: $($d.Name)")
        }
    }

    # --- Eredmény ------------------------------------------------------------
    Write-Host ''
    Write-Host "Win11Debloat $Tag  (SHA256: $hash)"
    Write-Host ("Config: {0}  |  {1} app, {2} tweak" -f $ConfigPath, @($cfg.Apps).Count, $usedTweaks.Count)

    $skipIds = @('RemoveApps', 'Apps', 'CreateRestorePoint')
    $unused = @($features | Where-Object { $usedTweaks -notcontains $_.FeatureId -and $skipIds -notcontains $_.FeatureId })
    if ($unused.Count -gt 0) {
        Write-Host ''
        Write-Host 'Elerheto, de a configodban nem szereplo tweakek:' -ForegroundColor Cyan
        foreach ($f in $unused) {
            $label = $null
            if ($labels.PSObject.Properties[$f.FeatureId]) { $label = $labels.($f.FeatureId).Label }
            Write-Host ("  {0,-34} {1}" -f $f.FeatureId, $label)
        }
    }

    foreach ($x in $warnings) { Write-Host "FIGYELEM: $x" -ForegroundColor Yellow }
    foreach ($x in $errors) { Write-Host "HIBA: $x" -ForegroundColor Red }

    if ($Tag -ne $pinnedTag -and $errors.Count -eq 0) {
        Write-Host ''
        Write-Host 'A config kompatibilis ezzel a verzioval. Atallashoz ird at a config\setup.psd1-ben:' -ForegroundColor Green
        Write-Host "    Tag     = '$Tag'"
        Write-Host "    Sha256  = '$hash'"
    }

    if ($errors.Count -gt 0) { exit 1 }
    Write-Host ''
    Write-Host 'OK' -ForegroundColor Green
    exit 0
} finally {
    Remove-Item -Path $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
