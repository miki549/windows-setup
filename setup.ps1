<#
.SYNOPSIS
    Friss Windows személyre szabása felügyelet nélkül.

.DESCRIPTION
    A config\setup.psd1 alapján: Windows Update, winget, Win11Debloat (rögzített
    verzió), programok, NVIDIA app, egyedi telepítők, nyomtató, Office, energiaséma,
    custom\ scriptek. Minden lépés állapota a WorkDir\state.json-ba kerül, így
    újraindítás vagy újrafuttatás után a kész lépéseket kihagyja.

.PARAMETER UpdatesOnly
    Csak egy Windows Update kört futtat (ezt hívja a SYSTEM ütemezett feladat).

.PARAMETER Reset
    Törli az állapotot, mindent elölről futtat.

.PARAMETER NoReboot
    A végén nem indít újra (a config RebootAtEnd beállítását felülírja).

.PARAMETER Test
    Tesztfuttatás (pl. Windows Sandboxban): kihagyja a visszaállítási pontot,
    a Windows Update-et és az újraindítást.
#>
[CmdletBinding()]
param(
    [switch]$UpdatesOnly,
    [switch]$Reset,
    [switch]$NoReboot,
    [switch]$Test,
    [string]$ConfigPath
)

$ErrorActionPreference = 'Stop'
$RepoRoot = $PSScriptRoot
if (-not $ConfigPath) { $ConfigPath = Join-Path $RepoRoot 'config\setup.psd1' }

# --- Windows PowerShell 5.1 + rendszergazda kell ----------------------------
if ($PSVersionTable.PSEdition -eq 'Core') {
    $fwd = @('-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    foreach ($k in $PSBoundParameters.Keys) {
        if ($PSBoundParameters[$k] -is [switch]) { if ($PSBoundParameters[$k]) { $fwd += "-$k" } }
        else { $fwd += @("-$k", "`"$($PSBoundParameters[$k])`"") }
    }
    Start-Process powershell.exe -ArgumentList $fwd -Verb RunAs
    exit
}
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    $fwd = @('-NoProfile', '-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
    foreach ($k in $PSBoundParameters.Keys) {
        if ($PSBoundParameters[$k] -is [switch]) { if ($PSBoundParameters[$k]) { $fwd += "-$k" } }
        else { $fwd += @("-$k", "`"$($PSBoundParameters[$k])`"") }
    }
    Start-Process powershell.exe -ArgumentList $fwd -Verb RunAs
    exit
}

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force
# A külső programok (pl. winget) UTF-8 kimenete így nem lesz kódolási szemét
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
# Ha valaki belekattint a setup ablakába, a konzol "Kijelölés" módba vált, és a következő
# kiírásnál MEGÁLLÍTJA a setupot (amíg Esc-et nem nyomnak). Ezért a gyors kijelölést (QuickEdit)
# kikapcsoljuk; másolni továbbra is lehet az ablak menüjéből (Szerkesztés > Kijelölés).
try {
    if (-not ('WinSetup.ConsoleMode' -as [type])) {
        Add-Type -Namespace 'WinSetup' -Name 'ConsoleMode' -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)] public static extern IntPtr GetStdHandle(int nStdHandle);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool GetConsoleMode(IntPtr hConsoleHandle, out uint lpMode);
[DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetConsoleMode(IntPtr hConsoleHandle, uint dwMode);
'@
    }
    $conIn = [WinSetup.ConsoleMode]::GetStdHandle(-10)   # STD_INPUT_HANDLE
    $conMode = [uint32]0
    if ([WinSetup.ConsoleMode]::GetConsoleMode($conIn, [ref]$conMode)) {
        $newMode = [uint64]$conMode
        if (($newMode -band 0x40) -ne 0) { $newMode -= 0x40 }   # ENABLE_QUICK_EDIT_MODE ki
        $newMode = $newMode -bor 0x80                           # ENABLE_EXTENDED_FLAGS
        [void][WinSetup.ConsoleMode]::SetConsoleMode($conIn, [uint32]$newMode)
    }
} catch { }
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$defaultConfig = -not $PSBoundParameters.ContainsKey('ConfigPath')
$cfg = Import-PowerShellDataFile -Path $ConfigPath
$WorkDir = [Environment]::ExpandEnvironmentVariables($cfg.WorkDir)

# A repót a munkakönyvtárba másoljuk, így az újraindítás utáni folytatás akkor is
# működik, ha pendrive-ról vagy a Letöltések mappából indítottad.
$ScriptPath = $PSCommandPath
$installedRoot = Join-Path $WorkDir 'repo'
if (-not $UpdatesOnly -and ($RepoRoot.TrimEnd('\') -ne $installedRoot.TrimEnd('\'))) {
    if (Test-Path $installedRoot) { Remove-Item $installedRoot -Recurse -Force }
    New-Item -ItemType Directory -Path $installedRoot -Force | Out-Null
    foreach ($item in 'setup.ps1', 'lib', 'config', 'custom', 'userfiles') {
        $src = Join-Path $RepoRoot $item
        if (Test-Path $src) { Copy-Item -Path $src -Destination $installedRoot -Recurse -Force }
    }
    # ISO-ról (teszt VM) másolva minden fájl írásvédett lenne: ezt leszedjük
    & attrib.exe -R "$installedRoot\*" /S /D | Out-Null
    $RepoRoot = $installedRoot
    $ScriptPath = Join-Path $installedRoot 'setup.ps1'
    if ($defaultConfig) { $ConfigPath = Join-Path $RepoRoot 'config\setup.psd1' }
}

Import-Module (Join-Path $RepoRoot 'lib\WinSetup.psm1') -Force
$DownloadDir = Join-Path $WorkDir 'downloads'
New-Item -ItemType Directory -Path $DownloadDir -Force | Out-Null
Initialize-SetupLog -Path (Join-Path $WorkDir 'setup.log')
$statePath = Join-Path $WorkDir 'state.json'
if ($Reset -and (Test-Path $statePath)) { Remove-Item $statePath -Force }
Initialize-SetupState -Path $statePath

function Resolve-RepoPath([string]$Relative) { return (Join-Path $RepoRoot $Relative) }

$doWindowsUpdate = $cfg.WindowsUpdate.Enabled -and -not $Test
if ($Test) { $NoReboot = $true; Write-Host 'TESZT MOD: visszaallitasi pont, Windows Update es ujrainditas kihagyva.' -ForegroundColor Cyan }

# ============================================================
# Windows Update egy kör (PSWindowsUpdate), újraindítás NÉLKÜL
# ============================================================
function Invoke-WindowsUpdatePass {
    Install-GalleryModule -Name PSWindowsUpdate
    Write-SetupLog 'Windows Update: frissitesek keresese es telepitese...'
    # Egyetlen hívás: keresés + letöltés + telepítés, menet közben naplózva
    $titles = New-Object 'System.Collections.Generic.HashSet[string]'
    Get-WindowsUpdate -AcceptAll -Install -IgnoreReboot -IgnoreUserInput -ErrorAction Continue |
        ForEach-Object { $_ } |
        ForEach-Object {
            Write-SetupLog ("  {0} {1}" -f $_.Result, $_.Title)
            if ($_.Title) { [void]$titles.Add([string]$_.Title) }
        }
    if ($titles.Count -eq 0) { Write-SetupLog 'Windows Update: nincs uj frissites.' }
    else { Write-SetupLog "Windows Update: $($titles.Count) frissites feldolgozva." }
    return $titles.Count
}

# ============================================================
# -UpdatesOnly: SYSTEM-ként, indításkor fut, amíg van frissítés
# ============================================================
if ($UpdatesOnly) {
    Write-SetupLog '=== Windows Update kor (utemezett feladat) ==='
    # A feladat SYSTEM-ként, láthatatlanul fut: a bejelentkezett felhasználónak üzenünk, hogy tudja
    function Send-UpdateNotice([string]$Text) {
        $msgExe = Join-Path $env:SystemRoot 'System32\msg.exe'
        if (Test-Path $msgExe) { try { & $msgExe '*' '/TIME:600' $Text 2>$null | Out-Null } catch { } }
    }
    Send-UpdateNotice 'WinSetup: a Windows frissitesek telepitese elindult a hatterben. A gep szukseg eseten magatol ujraindul; a Gephazban nem kell semmit csinalnod.'
    # Ha egy kör után nem kell újraindítás, de volt frissítés, rögtön újra keres (pl. a Defender
    # platform frissítése után jöhet még egy), így nem kell a következő indításig várni.
    while ($true) {
        $pass = [int](Get-SetupStateValue 'wu-passes') + 1
        Set-SetupStateValue 'wu-passes' $pass
        try {
            if (-not (Wait-Internet -TimeoutSeconds 600)) { throw 'nincs internet' }
            $count = Invoke-WindowsUpdatePass
        } catch {
            Write-SetupLog "Windows Update hiba: $($_.Exception.Message)" 'ERROR'
            $count = 0
        }
        if ((Test-PendingReboot) -and $pass -lt $cfg.WindowsUpdate.MaxPasses) {
            Write-SetupLog "Ujrainditas a frissitesek befejezesehez (kor: $pass/$($cfg.WindowsUpdate.MaxPasses))"
            Send-UpdateNotice 'WinSetup: frissitesek telepitve, a gep 2 perc mulva ujraindul a befejezeshez. Mentsd, amin dolgozol.'
            Start-Sleep -Seconds 120
            Restart-Computer -Force
            exit
        }
        if ($count -eq 0 -or $pass -ge $cfg.WindowsUpdate.MaxPasses) {
            Write-SetupLog 'Windows Update kesz, az utemezett feladat torolve.' 'OK'
            Send-UpdateNotice 'WinSetup: a Windows frissitesek telepitese befejezodott.'
            Unregister-UpdateTask
            break
        }
        Write-SetupLog 'Ujrainditas nem kell, ujabb kereses...'
    }
    exit
}

# ============================================================
# Fő folyamat
# ============================================================
Write-SetupLog '=================== WinSetup indul ==================='
Write-SetupLog "Repo: $RepoRoot | Config: $ConfigPath | Munkakonyvtar: $WorkDir"

# Ha közben újraindul a gép, bejelentkezéskor innen folytatja
if (-not $Test) { Register-ResumeTask -ScriptPath $ScriptPath }

if (-not (Wait-Internet -TimeoutSeconds 600)) {
    Write-SetupLog 'Nincs internetkapcsolat 10 perc utan sem. Kilepes; a kovetkezo bejelentkezeskor ujraprobalja.' 'ERROR'
    exit 1
}

# --- Visszaállítási pont ---------------------------------------------------
if ($cfg.RestorePoint -and -not $Test) {
    Invoke-SetupStep 'Visszaallitasi pont' {
        Enable-ComputerRestore -Drive "$env:SystemDrive\"
        foreach ($svc in 'VSS', 'swprv') { Set-Service -Name $svc -StartupType Manual -ErrorAction SilentlyContinue }
        # A Windows alapból 24 óránként csak egyet enged – ezt ideiglenesen feloldjuk
        $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
        Set-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -Value 0 -Type DWord
        try { Checkpoint-Computer -Description 'WinSetup' -RestorePointType 'MODIFY_SETTINGS' }
        finally { Remove-ItemProperty -Path $key -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue }
    }
}

# --- Windows Update (első kör, csak ha AtStart = $true) ---------------------
# Alapból kimarad: a frissítések a setup utáni újraindítástól a háttérben futnak.
if ($doWindowsUpdate -and $cfg.WindowsUpdate.AtStart) {
    Invoke-SetupStep 'Windows Update (1. kor)' { [void](Invoke-WindowsUpdatePass) }
}

# --- winget -----------------------------------------------------------------
$script:Winget = $null
Invoke-SetupStep 'winget elokeszitese' { $script:Winget = Initialize-Winget } -AlwaysRun

# --- Win11Debloat (rögzített verzió, hash-ellenőrzéssel) ------------------
if ($cfg.Debloat.Enabled) {
    Invoke-SetupStep "Win11Debloat $($cfg.Debloat.Tag)" {
        $configFile = Resolve-RepoPath $cfg.Debloat.Config
        if (-not (Test-Path $configFile)) { throw "Nincs meg a debloat config: $configFile" }
        $zip = Join-Path $DownloadDir 'Win11Debloat.zip'
        Invoke-SetupDownload -Url "https://github.com/Raphire/Win11Debloat/releases/download/$($cfg.Debloat.Tag)/Win11Debloat.zip" -OutFile $zip | Out-Null
        $hash = (Get-FileHash -Path $zip -Algorithm SHA256).Hash
        if ($hash -ne $cfg.Debloat.Sha256) { throw "Hash nem egyezik! Vart: $($cfg.Debloat.Sha256), kapott: $hash" }
        $dir = Join-Path $DownloadDir 'Win11Debloat'
        if (Test-Path $dir) { Remove-Item $dir -Recurse -Force }
        Expand-Archive -Path $zip -DestinationPath $dir -Force
        $ps1 = Get-ChildItem -Path $dir -Recurse -Filter 'Win11Debloat.ps1' | Select-Object -First 1
        if (-not $ps1) { throw 'Win11Debloat.ps1 nem talalhato a csomagban' }
        # -LogPath: a Win11Debloat.log a munkakönyvtárba kerül (a letöltések a végén törlődnek)
        $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($ps1.FullName)`"", '-Silent', '-Config', "`"$configFile`"", '-LogPath', "`"$WorkDir`"")
        # Külön, kis méretre tett ablakban fut: a Win11Debloat törli a képernyőt (Clear-Host) és
        # átállítja a konzol kódolását, ami a setup ablakában szétszedné a kiírást.
        Write-SetupLog "Win11Debloat kulon (talcara tett) ablakban fut, naplo: $(Join-Path $WorkDir 'Win11Debloat.log')"
        $p = Start-SetupProcess -FilePath 'powershell.exe' -ArgumentList $argList -WindowStyle Minimized -TimeoutMinutes 45
        if ($p.ExitCode -ne 0) { throw "Win11Debloat exit code: $($p.ExitCode)" }
    }

    # A Win11Debloat a OneDrive-ot wingettel távolítaná el, ami a felhasználónként telepített
    # OneDrive-nál nem mindig sikerül. Ha a listában van és még fent van, a saját eltávolítójával.
    $dbApps = @()
    try { $dbApps = @((Get-Content -Path (Resolve-RepoPath $cfg.Debloat.Config) -Raw -Encoding UTF8 | ConvertFrom-Json).Apps) } catch { }
    if ($dbApps -contains 'Microsoft.OneDrive') {
        Invoke-SetupStep 'OneDrive eltavolitasa' {
            $exe = @("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe") | Where-Object { Test-Path $_ }
            if (-not $exe) { return 'SKIP: nincs fent' }
            Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            $setupExe = @(
                @(Get-ChildItem -Path "$env:LOCALAPPDATA\Microsoft\OneDrive\*\OneDriveSetup.exe", "$env:ProgramFiles\Microsoft OneDrive\*\OneDriveSetup.exe" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
                "$env:SystemRoot\System32\OneDriveSetup.exe"
                "$env:SystemRoot\SysWOW64\OneDriveSetup.exe"
            ) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
            if (-not $setupExe) { throw 'Nincs meg a OneDriveSetup.exe' }
            $odArgs = @('/uninstall')
            if (Test-Path "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe") { $odArgs += '/allusers' }
            $p = Start-SetupProcess -FilePath $setupExe -ArgumentList $odArgs -TimeoutMinutes 10
            Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive' -ErrorAction SilentlyContinue
            if (@("$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe") | Where-Object { Test-Path $_ }) {
                throw "A OneDrive eltavolitasa nem sikerult (exit $($p.ExitCode))."
            }
        }
    }
}

# --- Háttérkép ---------------------------------------------------------------
if ($cfg.Wallpaper -and ($cfg.Wallpaper.Url -or $cfg.Wallpaper.File)) {
    Invoke-SetupStep 'Hatterkep' {
        $path = Expand-SetupPath $cfg.Wallpaper.Path
        $dir = Split-Path -Parent $path
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $src = $null
        if ($cfg.Wallpaper.File) { $src = Resolve-RepoPath $cfg.Wallpaper.File }
        if ($src -and (Test-Path -LiteralPath $src)) {
            # A pendrive-ra tett kép (a konfigurátorban a gépről tallózva); a kiterjesztése marad
            $path = [IO.Path]::ChangeExtension($path, [IO.Path]::GetExtension($src))
            Copy-Item -LiteralPath $src -Destination $path -Force
            (Get-Item -LiteralPath $path).IsReadOnly = $false
            Write-SetupLog "Hatterkep a pendriverol: $(Split-Path -Leaf $src)"
        } elseif ($cfg.Wallpaper.Url) {
            Invoke-SetupDownload -Url $cfg.Wallpaper.Url -OutFile $path | Out-Null
        } else {
            throw "Nincs meg a hatterkep: $($cfg.Wallpaper.File)"
        }
        if (-not ('WinSetupWallpaper' -as [type])) {
            Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class WinSetupWallpaper {
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    public static extern bool SystemParametersInfo(int uAction, int uParam, string lpvParam, int fuWinIni);
}
'@
        }
        Set-ItemProperty -Path 'HKCU:\Control Panel\Desktop' -Name Wallpaper -Value $path
        [void][WinSetupWallpaper]::SystemParametersInfo(20, 0, $path, 3)
    }
}

# --- Tálca: rögzített ikonok levétele (pl. Microsoft Store, Edge) ------------
if ($cfg.TaskbarUnpin) {
    Invoke-SetupStep 'Talca: rogzitett ikonok levetele' { Remove-TaskbarPin -AppName $cfg.TaskbarUnpin }
}

# --- winget programok ------------------------------------------------------
if ($script:Winget) {
    foreach ($id in $cfg.WingetApps) {
        # Ha közben a Store frissítette a wingetet, az útvonal megváltozhat
        if (-not (Get-WingetVersion $script:Winget)) { $script:Winget = Get-WingetExe }
        Invoke-SetupStep "winget: $id" { Install-WingetPackage -Winget $script:Winget -Id $id }
    }
} else {
    Write-SetupLog 'winget nem erheto el, a programok telepitese kimarad (ujrafuttataskor ujraprobalja).' 'ERROR'
    Add-SetupResult -Name 'winget programok' -Status 'HIBA' -Detail 'winget nem erheto el - futtasd ujra a setupot'
}

# --- Parancsikonok (a winget programokhoz) ------------------------------------
if ($cfg.Shortcuts -and $script:Winget) {
    Invoke-SetupStep 'Parancsikonok' {
        $desktop = [Environment]::GetFolderPath('Desktop')
        $shell = New-Object -ComObject WScript.Shell
        $missing = @()
        foreach ($s in $cfg.Shortcuts) {
            $wanted = Expand-SetupPath $s.Target
            $target = Resolve-ShortcutTarget -Target $wanted
            if (-not $target) { $missing += $s.Name; Write-SetupLog "Parancsikon: nincs meg a cel ($wanted)" 'WARN'; continue }
            $lnk = $shell.CreateShortcut((Join-Path $desktop "$($s.Name).lnk"))
            $lnk.TargetPath = $target
            $lnk.WorkingDirectory = Split-Path -Parent $target
            $lnk.Save()
        }
        if ($missing) { throw "Hianyzo cel: $($missing -join ', ')" }
    }
}

# --- NVIDIA app --------------------------------------------------------------
if ($cfg.NvidiaApp.Enabled) {
    Invoke-SetupStep 'NVIDIA app' {
        if ($cfg.NvidiaApp.OnlyIfNvidiaGpu -and -not (Test-NvidiaGpu)) { return 'SKIP: nincs NVIDIA GPU a gepben' }
        $url = $null
        try { $url = Resolve-NvidiaAppUrl -PageUrl $cfg.NvidiaApp.PageUrl } catch { Write-SetupLog "NVIDIA oldal hiba: $($_.Exception.Message)" 'WARN' }
        if (-not $url) {
            Write-SetupLog "NVIDIA link nem talalhato, tartalek: $($cfg.NvidiaApp.FallbackUrl)" 'WARN'
            $url = $cfg.NvidiaApp.FallbackUrl
        }
        Write-SetupLog "NVIDIA app: $url"
        $exe = Join-Path $DownloadDir 'NVIDIA_app.exe'
        Invoke-SetupDownload -Url $url -OutFile $exe | Out-Null
        [void](Invoke-Installer -FilePath $exe -Arguments $cfg.NvidiaApp.SilentArgs)
    }
}

# --- Egyedi telepítők --------------------------------------------------------
foreach ($inst in $cfg.Installers) {
    Invoke-SetupStep "Telepito: $($inst.Name)" {
        if ($inst.TrustCertUrl) {
            # A driver kiadójának tanúsítványa – így nem jön fel a "Telepíti ezt az eszközszoftvert?" ablak
            $cer = Join-Path $DownloadDir ("{0}.cer" -f $inst.Name)
            Invoke-SetupDownload -Url $inst.TrustCertUrl -OutFile $cer | Out-Null
            Import-Certificate -FilePath $cer -CertStoreLocation 'Cert:\LocalMachine\TrustedPublisher' | Out-Null
        }
        $file = Join-Path $DownloadDir ("{0}.exe" -f $inst.Name)
        Invoke-SetupDownload -Url $inst.Url -OutFile $file | Out-Null
        [void](Invoke-Installer -FilePath $file -Arguments $inst.SilentArgs)
    }
}

# --- Nyomtatók ---------------------------------------------------------------
foreach ($pr in $cfg.Printers) {
    Invoke-SetupStep "Nyomtato: $($pr.Name)" {
        if (-not $pr.DriverZipUrl) { return 'SKIP: nincs megadva DriverZipUrl (lasd README)' }
        $safe = $pr.Name -replace '[^\w]', '_'
        $zip = Join-Path $DownloadDir "$safe-driver.zip"
        Invoke-SetupDownload -Url $pr.DriverZipUrl -OutFile $zip | Out-Null
        Install-PrinterPackage -ZipPath $zip -ExtractDir (Join-Path $DownloadDir "$safe-driver") `
            -DriverName $pr.DriverName -PrinterName $pr.Name -PrinterIp $pr.PrinterIp
    }
}

# --- Office --------------------------------------------------------------------
# Az Office Deployment Tool-t közvetlenül a Microsofttól tölti le, így a wingettől független.
if ($cfg.Office.Enabled) {
    Invoke-SetupStep 'Office' {
        $xml = Resolve-RepoPath $cfg.Office.Config
        if (-not (Test-Path $xml)) { throw "Nincs meg az Office config: $xml" }
        $odtUrl = $cfg.Office.OdtUrl
        if (-not $odtUrl) { $odtUrl = 'https://officecdn.microsoft.com/pr/wsus/setup.exe' }
        Install-Office -ConfigXml $xml -OdtUrl $odtUrl -DownloadDir $DownloadDir
    }
}

# --- Energiaséma, kijelző, alvás -------------------------------------------
# Pontosan a configban megadottat alkalmazza (a konfigurátorban állítod, gépenként).
if ($cfg.Power) {
    Invoke-SetupStep 'Energiasema' {
        if ($cfg.Power.Plan) { Set-SetupPowerPlan -Plan $cfg.Power.Plan }
        $timeouts = [ordered]@{
            'monitor-timeout-ac' = $cfg.Power.MonitorAC
            'standby-timeout-ac' = $cfg.Power.SleepAC
            'monitor-timeout-dc' = $cfg.Power.MonitorDC
            'standby-timeout-dc' = $cfg.Power.SleepDC
        }
        foreach ($k in $timeouts.Keys) {
            if ($null -ne $timeouts[$k]) { & powercfg.exe /change $k ([int]$timeouts[$k]) | Out-Null }
        }
    }
}

# --- Laptop: kijelző frissítési frekvenciája az áramforrás szerint ----------
if ($cfg.RefreshRate -and $cfg.RefreshRate.Enabled) {
    Invoke-SetupStep 'Kijelzo frekvencia (toltorol / akkurol)' {
        Register-RefreshRateTask -AcHz ([int]$cfg.RefreshRate.AC) -DcHz ([int]$cfg.RefreshRate.DC)
        Write-SetupLog ("Kijelzo: toltorol {0} Hz, akkurol {1} Hz (utemezett feladat: WinSetup-RefreshRate)" -f $cfg.RefreshRate.AC, $cfg.RefreshRate.DC)
    }
}

# --- Felhasználói fájlok (pl. .ssh) a %USERPROFILE%-ba ----------------------
if ($cfg.UserFiles -and $cfg.UserFiles.Enabled) {
    $ufDir = Resolve-RepoPath $cfg.UserFiles.Dir
    if (Test-Path $ufDir) {
        Invoke-SetupStep 'Felhasznaloi fajlok (pl. .ssh)' {
            $items = @(Get-ChildItem -Path $ufDir -Force)
            if ($items.Count -eq 0) { return 'SKIP: nincs masolando fajl' }
            foreach ($it in $items) {
                Copy-Item -Path $it.FullName -Destination (Join-Path $env:USERPROFILE $it.Name) -Recurse -Force
                Write-SetupLog "Felhasznaloi fajl bemasolva: $($it.Name)"
            }
            # A .ssh jogosultságainak szigorítása (az OpenSSH megköveteli): csak a felhasználó, a SYSTEM
            # és a rendszergazdák férjenek hozzá. A mappa kapja a jogokat, a fájlok tőle öröklik.
            $ssh = Join-Path $env:USERPROFILE '.ssh'
            if (Test-Path $ssh) {
                & attrib.exe -R "$ssh\*" /S /D | Out-Null   # pendrive / ISO: ne legyen írásvédett (known_hosts!)
                $sid = ([Security.Principal.WindowsIdentity]::GetCurrent()).User.Value
                & icacls.exe $ssh /inheritance:r /grant:r "*${sid}:(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
                & icacls.exe "$ssh\*" /reset /t /c /q | Out-Null
                Write-SetupLog '.ssh jogosultsagai szigoritva (felhasznalo, SYSTEM, rendszergazdak).'
            }
            # A ProgramData-ba masolt (ideiglenes) peldany torlese, hogy ne maradjon ott kulcs
            Remove-Item -Path $ufDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# --- Git: felhasználó beállítása + repók klónozása --------------------------
# A programok (Git) és a felhasználói fájlok (.ssh kulcsok) után fut.
if ($cfg.Git -and ($cfg.Git.Name -or $cfg.Git.Email -or @($cfg.Git.Repos | Where-Object { $_ }).Count -gt 0)) {
    Invoke-SetupStep 'Git: beallitas es repok klonozasa' {
        $git = Get-GitExe
        if (-not $git) { throw 'A Git nincs telepitve vagy nem talalhato (a programok kozott be kell pipalni).' }
        if ($cfg.Git.Name) { & $git config --global user.name $cfg.Git.Name }
        if ($cfg.Git.Email) { & $git config --global user.email $cfg.Git.Email }
        $repos = @($cfg.Git.Repos | Where-Object { $_ })
        if ($repos.Count -eq 0) { return }
        $dir = Expand-SetupPath $cfg.Git.CloneDir
        if (-not $dir) { $dir = Join-Path $env:USERPROFILE 'repositories' }
        if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $failed = @(Invoke-GitClone -Git $git -Repos $repos -Directory $dir)
        if ($failed.Count -gt 0) { throw "Nem sikerult klonozni: $($failed -join ', ')" }
    }
}

# --- VS Code bővítmények ----------------------------------------------------
$vsExtensions = @($cfg.VsCodeExtensions | Where-Object { $_ })
if ($vsExtensions.Count -gt 0) {
    Invoke-SetupStep 'VS Code bovitmenyek' {
        $failed = @(Install-VsCodeExtensions -Extensions $vsExtensions)
        if ($failed.Count -gt 0) { throw "Nem sikerult telepiteni: $($failed -join ', ')" }
    }
}

# --- Tailscale: automatikus csatlakozás a tailnethez -------------------------
# Az auth key külön fájlban van (config\tailscale-authkey.txt); sikeres használat után törli.
if ($cfg.Tailscale -and $cfg.Tailscale.Enabled) {
    Invoke-SetupStep 'Tailscale csatlakozas' {
        $keyFile = Resolve-RepoPath 'config\tailscale-authkey.txt'
        if (-not (Test-Path $keyFile)) { return 'SKIP: nincs auth key (config\tailscale-authkey.txt)' }
        # Sikertelen próbánál a kulcs az újrafuttatáshoz megmarad: csak a rendszergazdák és a SYSTEM olvashatja
        & icacls.exe $keyFile /inheritance:r /grant:r '*S-1-5-32-544:F' '*S-1-5-18:F' | Out-Null
        $key = ([string](Get-Content -Path $keyFile -Raw)).Trim()
        if (-not $key) { return 'SKIP: ures auth key' }
        Connect-Tailscale -AuthKey $key -Unattended:([bool]$cfg.Tailscale.Unattended) -ExtraArgs ([string]$cfg.Tailscale.ExtraArgs)
        Remove-Item -LiteralPath $keyFile -Force -ErrorAction SilentlyContinue   # ne maradjon a gepen
    }
}

# --- Minden frissítése -------------------------------------------------------
if ($cfg.UpgradeAll -and $script:Winget) {
    Invoke-SetupStep 'winget upgrade --all' {
        $upArgs = @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
        $p = Start-SetupProcess -FilePath $script:Winget -ArgumentList $upArgs -NoNewWindow -TimeoutMinutes 120
        Write-SetupLog "winget upgrade --all: exit $($p.ExitCode)"
    } -AlwaysRun
}

# --- Indítópult: mely programok induljanak a géppel --------------------------
$startupItems = @($cfg.StartupApps | Where-Object { $_ -and $_.Name })
if ($startupItems.Count -gt 0) {
    Invoke-SetupStep 'Inditopult (automatikusan indulo programok)' {
        foreach ($s in $startupItems) {
            $loc = if ($s.Location) { [string]$s.Location } else { 'Run' }
            $en = [bool]$s.Enabled
            $isRun = $loc -in @('Run', 'HKCU', 'HKLM', 'HKLM32')
            if ($en -and $s.Command -and $isRun) {
                $runLoc = if ($loc -eq 'Run') { 'HKCU' } else { $loc }
                $res = Add-StartupRunEntry -Name $s.Name -Command $s.Command -Location $runLoc
                if ($res -eq 'created') { Write-SetupLog "Inditopult: '$($s.Name)' bejegyzes letrehozva" }
            }
            # A Run bejegyzéseknél mindhárom kulcsba írja a jóváhagyást: a friss gépen a program
            # más helyre (felhasználói / gépszintű) is beírhatja magát, mint ezen a gépen.
            $apprLoc = if ($isRun) { 'Run' } else { $loc }
            Set-StartupApproval -Name $s.Name -Enabled $en -Location $apprLoc
            Write-SetupLog ("Inditopult: '{0}' {1}" -f $s.Name, $(if ($en) { 'engedelyezve' } else { 'letiltva' }))
        }
    }
}

# --- Start menü és tálca: rögzített appok -------------------------------------
# A Windows a következő bejelentkezéskor (a setup végi újraindítás után) teszi ki őket.
$pinItems = @()
if ($cfg.Pins) { $pinItems = @($cfg.Pins.Items | Where-Object { $_ -and ($_.Start -or $_.Taskbar) }) }
if ($pinItems.Count -gt 0) {
    Invoke-SetupStep 'Start menu es talca: rogzitett appok' {
        $r = Set-StartAndTaskbarPins -Items $pinItems -TaskbarReplace ([bool]$cfg.Pins.TaskbarReplace) -LayoutDir (Join-Path $WorkDir 'layout')
        Write-SetupLog ("Rogzites: {0} Start menu es {1} talca elem; a kovetkezo bejelentkezeskor jelennek meg." -f $r.Start, $r.Taskbar)
        if (@($r.Missing).Count -gt 0) { Write-SetupLog ("Nem talalt parancsikon, kimarad: {0}" -f (@($r.Missing) -join ', ')) 'WARN' }
    }
}

# ============================================================
# Kézi telepítők – SZÁNDÉKOSAN a végén (csak a saját scriptek jönnek utánuk), mert ezeket végig kell kattintani.
# Minden automatikus lépés előttük lefut; a setup megvárja, amíg végzel.
# ============================================================
foreach ($mi in $cfg.ManualInstallers) {
    Invoke-SetupStep "Kezi telepito: $($mi.Name)" {
        if ($mi.SkipIfPrinter -and (Get-Printer -Name $mi.SkipIfPrinter -ErrorAction SilentlyContinue)) {
            return 'SKIP: mar telepitve'
        }
        $file = Join-Path $DownloadDir $mi.FileName
        Invoke-SetupDownload -Url $mi.Url -OutFile $file | Out-Null
        Write-Host ''
        Write-SetupLog "KEZI LEPES: $($mi.Name). Kattints vegig a telepiton; a setup megvarja, utana befejezi a munkat." 'WARN'
        $p = Start-SetupProcess -FilePath $file -TimeoutMinutes 180
        Wait-ProcessByName -Name $mi.WaitFor -TimeoutMinutes 180
        if ($mi.SkipIfPrinter -and -not (Get-Printer -Name $mi.SkipIfPrinter -ErrorAction SilentlyContinue)) {
            throw ("A telepito lefutott (exit {0}), de '{1}' nyomtato nem jott letre." -f $p.ExitCode, $mi.SkipIfPrinter)
        }
    }
}

# --- Saját scriptek (custom\*.ps1) – SZÁNDÉKOSAN a legutolsó lépés, minden más után ---
# Sorrend + kiválasztás: ha a configban van CustomScripts.Order, AZ dönti el, mely scriptek
# futnak és milyen sorrendben (ezt a grafikus konfigurátor állítja). Ha nincs Order, minden
# .ps1 fut, fájlnév szerinti sorrendben.
if ($cfg.CustomScripts.Enabled) {
    $customDir = Resolve-RepoPath $cfg.CustomScripts.Dir
    if (Test-Path $customDir) {
        $customFiles = @(Get-ChildItem -Path $customDir -Filter '*.ps1' -File)
        if ($cfg.CustomScripts.Contains('Order') -and $null -ne $cfg.CustomScripts.Order) {
            $orderedCustom = foreach ($name in @($cfg.CustomScripts.Order)) {
                $hit = $customFiles | Where-Object { $_.Name -eq $name } | Select-Object -First 1
                if ($hit) { $hit } else { Write-SetupLog "Custom: a listaban megadott '$name' nincs meg a mappaban" 'WARN' }
            }
        } else {
            $orderedCustom = $customFiles | Sort-Object Name
        }
        foreach ($f in $orderedCustom) {
            Invoke-SetupStep "Custom: $($f.Name)" {
                # Külön folyamatban fut, így egy 'exit' a scriptben nem állítja le a setupot
                $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$($f.FullName)`"")
                $p = Start-SetupProcess -FilePath 'powershell.exe' -ArgumentList $argList -NoNewWindow -WorkingDirectory $customDir -TimeoutMinutes 60
                if ($p.ExitCode -ne 0) { throw "exit code: $($p.ExitCode)" }
            }
        }
    }
}

# ============================================================
# Összefoglaló, takarítás, újraindítás
# ============================================================
$results = Get-SetupResults
$summary = $results | Format-Table -AutoSize -Wrap | Out-String -Width 200
Write-SetupLog "Osszefoglalo:`n$summary"
$summaryPath = Join-Path $WorkDir 'summary.txt'
$summary | Set-Content -Path $summaryPath -Encoding UTF8
$desktop = [Environment]::GetFolderPath('Desktop')
Copy-Item -Path (Join-Path $WorkDir 'setup.log') -Destination (Join-Path $desktop 'setup_log.txt') -Force
Copy-Item -Path $summaryPath -Destination (Join-Path $desktop 'setup_osszefoglalo.txt') -Force

$failed = @($results | Where-Object { $_.Status -eq 'HIBA' })
$rerunLnk = Join-Path $desktop 'WinSetup ujrafuttatasa.lnk'
if ($failed.Count -gt 0) {
    # Asztali ikon az újrafuttatáshoz: a kész lépéseket kihagyja, csak a hibásakat próbálja újra
    $shell = New-Object -ComObject WScript.Shell
    $lnk = $shell.CreateShortcut($rerunLnk)
    $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $lnk.Arguments = "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$ScriptPath`""
    $lnk.WorkingDirectory = $RepoRoot
    $lnk.Save()
    Write-SetupLog "$($failed.Count) lepes sikertelen. Az asztali 'WinSetup ujrafuttatasa' ikonnal inditsd ujra: a kesz lepeseket kihagyja." 'WARN'
} else {
    Remove-Item -Path $rerunLnk -Force -ErrorAction SilentlyContinue
}

Unregister-ResumeTask
if ($doWindowsUpdate) {
    # Újraindítás után SYSTEM-ként folytatja a frissítéseket, bejelentkezés nélkül is
    Register-UpdateTask -ScriptPath $ScriptPath
    Write-SetupLog 'Windows Update utemezett feladat beallitva: ujrainditas utan a hatterben folytatja.'
}

Remove-Item -Path $DownloadDir -Recurse -Force -ErrorAction SilentlyContinue
Write-SetupLog '=================== WinSetup vege ==================='
Write-SetupLog 'Ha valami gond van: rstrui.exe, es a "WinSetup" visszaallitasi pont.'

if ($cfg.RebootAtEnd -and -not $NoReboot) {
    Write-SetupLog 'Ujrainditas 60 masodperc mulva (megszakitas: shutdown /a)'
    & shutdown.exe /r /t 60 /c "WinSetup kesz - ujrainditas 60 mp mulva (megszakitas: shutdown /a)"
}
