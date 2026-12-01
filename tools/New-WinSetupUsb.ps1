<#
.SYNOPSIS
    Személyre szabott Windows 11 telepítő pendrive készítése VAGY frissítése egy profil alapján.

.DESCRIPTION
    A grafikus konfigurátor (tools\Build-WinSetupUSB.ps1) hívja meg, de kézzel is futtatható.

    -Mode Full (alapértelmezés) – lassú, a pendrive-ot LETÖRLI:
      1. legenerálja a személyre szabást (windows-setup mappa + autounattend.xml),
      2. FAT32-re formázza a pendrive-ot (GPT, UEFI boot),
      3. rámásolja a Windows ISO tartalmát (ha nem fér el, a Windows-képet tömöríti),
      4. rámásolja a személyre szabást.

    -Mode PersonalizationOnly – gyors, NEM formáz, a Windowshoz nem nyúl:
      egy MÁR elkészített Windows telepítő pendrive-on csak az autounattend.xml-t és a
      windows-setup mappát cseréli az új beállításokra.

    -Mode TestIso – pendrive nélkül: ugyanezt a személyre szabást egy teszt ISO-ra teszi
      (WinSetup-test.iso), és elindítja vele a Hyper-V tesztet (tools\Start-HyperVTest.ps1).

    Csak USB-meghajtót fogad el, a rendszer-/boot-lemezt kizárja.

.PARAMETER ProfilePath
    A konfigurátor által kiírt profil (JSON). Beolvasás után törlődik (jelszót tartalmazhat).

.PARAMETER DiskNumber
    A cél USB-meghajtó lemezszáma (Get-Disk). A konfigurátor adja meg.

.PARAMETER Mode
    Full | PersonalizationOnly | TestIso (lásd fent). TestIso módban nem kell -DiskNumber.

.PARAMETER Force
    Kihagyja a megerősítést. A GUI csak a PersonalizationOnly módhoz adja meg; a teljes
    módnál a törlés előtt mindig be kell gépelni, hogy IGEN.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProfilePath,
    [int]$DiskNumber = -1,
    [ValidateSet('Full', 'PersonalizationOnly', 'TestIso')][string]$Mode = 'Full',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Write-BuildStep([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-BuildWarn([string]$Text) { Write-Host $Text -ForegroundColor Yellow }

# ------------------------------------------------------------
# PowerShell data file (.psd1) szerializálás – a módosított config kiírásához
# ------------------------------------------------------------
function ConvertTo-Psd1 {
    param($InputObject, [int]$Indent = 0)
    $pad = '    ' * $Indent
    $pad2 = '    ' * ($Indent + 1)
    if ($null -eq $InputObject) { return '$null' }
    if ($InputObject -is [bool]) { if ($InputObject) { return '$true' } else { return '$false' } }
    if ($InputObject -is [int] -or $InputObject -is [long] -or $InputObject -is [double] -or $InputObject -is [decimal]) { return "$InputObject" }
    if ($InputObject -is [string]) { return "'" + ($InputObject -replace "'", "''") + "'" }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Count -eq 0) { return '@{}' }
        $lines = foreach ($k in $InputObject.Keys) {
            $keyStr = if ("$k" -match '^[A-Za-z_][A-Za-z0-9_]*$') { "$k" } else { "'" + ("$k" -replace "'", "''") + "'" }
            "$pad2$keyStr = " + (ConvertTo-Psd1 $InputObject[$k] ($Indent + 1))
        }
        return "@{`r`n" + ($lines -join "`r`n") + "`r`n$pad}"
    }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) {
        $props = @($InputObject.PSObject.Properties)
        if ($props.Count -eq 0) { return '@{}' }
        $lines = foreach ($p in $props) {
            $keyStr = if ($p.Name -match '^[A-Za-z_][A-Za-z0-9_]*$') { $p.Name } else { "'" + ($p.Name -replace "'", "''") + "'" }
            "$pad2$keyStr = " + (ConvertTo-Psd1 $p.Value ($Indent + 1))
        }
        return "@{`r`n" + ($lines -join "`r`n") + "`r`n$pad}"
    }
    if ($InputObject -is [System.Collections.IEnumerable]) {
        $items = @($InputObject)
        if ($items.Count -eq 0) { return '@()' }
        $lines = foreach ($it in $items) { "$pad2" + (ConvertTo-Psd1 $it ($Indent + 1)) }
        return "@(`r`n" + ($lines -join "`r`n") + "`r`n$pad)"
    }
    return "'" + ("$InputObject" -replace "'", "''") + "'"
}

# ------------------------------------------------------------
# office.xml a profil alapján
# ------------------------------------------------------------
function New-OfficeXml {
    param(
        [Parameter(Mandatory)][string]$Product,
        [Parameter(Mandatory)][string]$Channel,
        [Parameter(Mandatory)][string[]]$Languages,
        [Parameter(Mandatory)][string[]]$SelectedApps
    )
    # Minden lehetséges Office-app; a ki NEM választottak ExcludeApp-ként kerülnek bele.
    $standard = @('Word', 'Excel', 'PowerPoint', 'Access', 'Outlook', 'OneNote', 'Publisher')
    $always = @('Groove', 'Lync', 'OneDrive', 'Teams')   # ezeket sosem akarjuk
    $exclude = @($always + @($standard | Where-Object { $SelectedApps -notcontains $_ })) | Select-Object -Unique
    $langXml = ($Languages | ForEach-Object { "      <Language ID=`"$_`" />" }) -join "`r`n"
    $exclXml = ($exclude | ForEach-Object { "      <ExcludeApp ID=`"$_`" />" }) -join "`r`n"
    return @"
<?xml version="1.0" encoding="utf-8"?>
<!-- Az Office Deployment Tool (setup.exe /configure) config-ja. A konfigurátor generálta. -->
<Configuration>
  <Add OfficeClientEdition="64" Channel="$Channel">
    <Product ID="$Product">
$langXml
$exclXml
    </Product>
  </Add>
  <RemoveMSI />
  <Updates Enabled="TRUE" Channel="$Channel" />
  <Property Name="FORCEAPPSHUTDOWN" Value="TRUE" />
  <Display Level="None" AcceptEULA="TRUE" />
</Configuration>
"@
}

# ------------------------------------------------------------
# A Windows-kép (install.wim) kiadásai
# ------------------------------------------------------------
function Get-WimIndexInfo {
    param([Parameter(Mandatory)][string]$ImageFile)
    $lines = & dism.exe /English /Get-WimInfo /WimFile:"$ImageFile" 2>$null
    $list = @(); $cur = $null
    foreach ($l in $lines) {
        if ($l -match '^\s*Index\s*:\s*(\d+)') { if ($cur) { $list += $cur }; $cur = [pscustomobject]@{ Index = [int]$Matches[1]; Name = '' } }
        elseif ($cur -and $l -match '^\s*Name\s*:\s*(.+?)\s*$') { $cur.Name = $Matches[1] }
    }
    if ($cur) { $list += $cur }
    return $list
}

# ------------------------------------------------------------
# Repó megadása -> git URL ('tulajdonos/repo', 'repo' vagy kész URL)
# ------------------------------------------------------------
function ConvertTo-GitUrl {
    param([string]$Repo, [string]$Method, [string]$User)
    $r = ([string]$Repo).Trim()
    if (-not $r) { return $null }
    if ($r -match '^(https?://|git@|ssh://)') { return $r }
    if ($r -notmatch '/') {
        if (-not $User) { throw "A(z) '$r' repohoz kell a GitHub felhasznalonev (vagy ird igy: tulajdonos/repo)." }
        $r = "$User/$r"
    }
    $r = $r -replace '\.git$', ''
    if ($Method -eq 'HTTPS') { return "https://github.com/$r.git" }
    return "git@github.com:$r.git"
}

# ------------------------------------------------------------
# Wi-Fi profil az autounattend.xml-be: a profil fájlként kerül bele, a specialize szakaszban a
# netsh importálja (automatikus csatlakozás), majd a jelszót tartalmazó fájlt törli a lemezről.
# ------------------------------------------------------------
function New-WifiUnattendParts {
    param([Parameter(Mandatory)][string]$Ssid, [string]$Password, [string]$Auth = 'WPA2PSK', [bool]$Hidden)
    $ssidX = [System.Security.SecurityElement]::Escape($Ssid)
    if ($Auth -eq 'open') {
        $sec = '<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>'
    } else {
        $authName = if ($Auth -eq 'WPA3SAE') { 'WPA3SAE' } else { 'WPA2PSK' }
        $sec = "<authEncryption><authentication>$authName</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>" +
               "<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>$([System.Security.SecurityElement]::Escape($Password))</keyMaterial></sharedKey>"
    }
    $nonBroadcast = if ($Hidden) { 'true' } else { 'false' }
    $profileXml = '<?xml version="1.0"?>' + "`r`n" +
        '<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">' +
        "<name>$ssidX</name><SSIDConfig><SSID><name>$ssidX</name></SSID><nonBroadcast>$nonBroadcast</nonBroadcast></SSIDConfig>" +
        '<connectionType>ESS</connectionType><connectionMode>auto</connectionMode>' +
        "<MSM><security>$sec</security></MSM></WLANProfile>"
    $wifiPath = 'C:\Windows\Setup\Scripts\Wifi.xml'
    $file = "`t`t<File path=`"$wifiPath`">" + [System.Security.SecurityElement]::Escape($profileXml) + '</File>'
    $block = "`t{`r`n" +
             "`t`tStart-Service -Name 'WlanSvc' -ErrorAction 'SilentlyContinue';`r`n" +
             "`t`tnetsh.exe wlan add profile filename=`"$wifiPath`" user=all;`r`n" +
             "`t`tRemove-Item -LiteralPath '$wifiPath' -Force -ErrorAction 'SilentlyContinue';`r`n" +
             "`t};"
    return [pscustomobject]@{ File = $file; Specialize = [System.Security.SecurityElement]::Escape($block) }
}

# ------------------------------------------------------------
# Pendrive segédfüggvények
# ------------------------------------------------------------
# A lemez azon kötetének gyökere (pl. 'E:'), amelyen Windows telepítő van; ha nincs, $null
function Get-UsbInstallRoot {
    param([Parameter(Mandatory)][int]$DiskNumber)
    foreach ($part in @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue)) {
        $dl = $part.DriveLetter
        if ($null -eq $dl -or [int][char]$dl -eq 0) { continue }
        $root = "$($dl):"
        if (Test-Path (Join-Path $root 'sources\boot.wim')) { return $root }
    }
    return $null
}

function Get-FolderBytes {
    param([string]$Path)
    if (-not $Path -or -not (Test-Path $Path)) { return [long]0 }
    $sum = (Get-ChildItem -Path $Path -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
    if ($sum) { return [long]$sum }
    return [long]0
}

# A személyre szabás (autounattend.xml + windows-setup mappa) a pendrive gyökerébe.
# /MIR: a pendrive-on lévő régi windows-setup mappát pontosan erre cseréli (a már nem kellő fájlokat törli).
function Copy-PayloadToUsb {
    param([Parameter(Mandatory)][string]$UsbRoot, [Parameter(Mandatory)]$Bundle)
    Copy-Item -Path $Bundle.Unattend -Destination (Join-Path $UsbRoot 'autounattend.xml') -Force
    $dst = Join-Path $UsbRoot 'windows-setup'
    $rc = Start-Process robocopy.exe -ArgumentList @("`"$($Bundle.Payload)`"", "`"$dst`"", '/MIR', '/R:2', '/W:2', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') -Wait -PassThru -WindowStyle Hidden
    if ($rc.ExitCode -ge 8) { throw "A windows-setup mappa masolasa sikertelen (robocopy exit $($rc.ExitCode))." }
}

# ============================================================
# 0) Előfeltételek
# ============================================================
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Rendszergazdakent futtasd.' }
if (-not (Test-Path $ProfilePath)) { throw "Nincs meg a profil: $ProfilePath" }
if ($Mode -ne 'TestIso' -and $DiskNumber -lt 0) { throw 'Add meg a pendrive lemezszamat: -DiskNumber' }
$p = Get-Content -Path $ProfilePath -Raw -Encoding UTF8 | ConvertFrom-Json
# A profil a jelszót is tartalmazhatja: beolvasás után ne maradjon a TEMP-ben
Remove-Item -LiteralPath $ProfilePath -Force -ErrorAction SilentlyContinue

$winIso = $p.WindowsIso
if ($Mode -eq 'Full' -and (-not $winIso -or -not (Test-Path $winIso))) { throw "Nincs meg a Windows ISO: $winIso" }
$templatePath = Join-Path $RepoRoot 'config\autounattend.template.xml'
if (-not (Test-Path $templatePath)) { throw "Nincs meg az autounattend sablon: $templatePath" }

# ============================================================
# 1) A cél USB ellenőrzése + megerősítés
# ============================================================
$usbRoot = $null
if ($Mode -ne 'TestIso') {
    $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
    if ($disk.BusType -ne 'USB') { throw "Biztonsagi okbol csak USB-meghajtora irok. A(z) $DiskNumber. lemez busza: $($disk.BusType)." }
    if ($disk.IsBoot -or $disk.IsSystem) { throw 'A kivalasztott lemez rendszer-/boot-lemez. Megszakitva.' }

    $sizeGb = [math]::Round($disk.Size / 1GB, 1)
    $usbRoot = $null
    if ($Mode -eq 'Full') {
        Write-Host ''
        Write-Host '  ====================  FIGYELEM  ====================' -ForegroundColor Red
        Write-Host "  A kovetkezo meghajto MINDEN adata torlodik:" -ForegroundColor Red
        Write-Host ("    Lemez {0}: {1} ({2} GB, {3})" -f $disk.Number, $disk.FriendlyName, $sizeGb, $disk.BusType) -ForegroundColor White
        $vols = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Get-Volume -ErrorAction SilentlyContinue
        foreach ($v in $vols) { if ($v.DriveLetter) { Write-Host ("      {0}:  {1}" -f $v.DriveLetter, $v.FileSystemLabel) -ForegroundColor White } }
        Write-Host '  ===================================================' -ForegroundColor Red
        Write-Host ''
        if (-not $Force) {
            $ans = Read-Host 'Ha biztosan EZT a meghajtot akarod torolni, ird be: IGEN'
            if ($ans -ne 'IGEN') { Write-BuildWarn 'Megszakitva.'; exit 1 }
        }
    } else {
        $usbRoot = Get-UsbInstallRoot -DiskNumber $DiskNumber
        if (-not $usbRoot) {
            throw "A(z) $DiskNumber. lemezen nincs Windows telepito (sources\boot.wim), vagy nincs meghajtobetuje. Elobb a teljes modot futtasd."
        }
        Write-Host ''
        Write-Host '  ===========  CSAK A BEALLITASOK FRISSULNEK  ===========' -ForegroundColor Cyan
        Write-Host ("    Lemez {0}: {1} ({2} GB) -> {3}" -f $disk.Number, $disk.FriendlyName, $sizeGb, $usbRoot) -ForegroundColor White
        Write-Host '    A Windows NEM valtozik. Az autounattend.xml es a windows-setup mappa' -ForegroundColor White
        Write-Host '    felulirodik (a pendrive-on kezzel vegzett modositasok elvesznek).' -ForegroundColor White
        Write-Host '  ======================================================' -ForegroundColor Cyan
        Write-Host ''
        if (-not $Force) {
            $ans = Read-Host 'Folytatod? (I/N)'
            if ($ans -notmatch '^(i|igen|y|yes)$') { Write-BuildWarn 'Megszakitva.'; exit 1 }
        }
    }
}

# ============================================================
# 2) Payload összeállítása (windows-setup mappa + autounattend.xml)
# ============================================================
$stage = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-usb-' + [guid]::NewGuid().ToString('N'))
$payload = Join-Path $stage 'windows-setup'
New-Item -ItemType Directory -Path $payload -Force | Out-Null
try {
    Write-BuildStep 'Szemelyre szabas osszeallitasa...'
    foreach ($item in 'setup.ps1', 'bootstrap.ps1', 'start.bat', 'lib', 'custom') {
        $src = Join-Path $RepoRoot $item
        if (Test-Path $src) { Copy-Item -Path $src -Destination $payload -Recurse -Force }
    }
    # Felhasználói fájlok (pl. .ssh) a payload\userfiles mappába – a kész gép %USERPROFILE%-jába kerülnek
    if ($p.UserFolders -and @($p.UserFolders).Count -gt 0) {
        $ufDir = Join-Path $payload 'userfiles'
        New-Item -ItemType Directory -Path $ufDir -Force | Out-Null
        foreach ($src in @($p.UserFolders)) {
            if (-not (Test-Path $src)) { throw "Nincs meg a felhasznaloi mappa: $src" }
            Copy-Item -Path $src -Destination (Join-Path $ufDir (Split-Path -Leaf $src)) -Recurse -Force
            Write-BuildStep "Felhasznaloi mappa hozzaadva: $src"
        }
    }
    $cfgDir = Join-Path $payload 'config'
    New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
    Copy-Item -Path (Join-Path $RepoRoot 'config\debloat.json') -Destination $cfgDir -Force

    # setup.psd1: a repo alapértelmezéseit töltjük be, és a profil szerinti részeket írjuk felül
    $base = Import-PowerShellDataFile -Path (Join-Path $RepoRoot 'config\setup.psd1')
    $base.WingetApps = @($p.WingetApps)
    $base.TaskbarUnpin = @($p.TaskbarUnpin)
    $base.Shortcuts = @($p.Shortcuts | ForEach-Object { @{ Name = $_.Name; Target = $_.Target } })
    if ($p.WallpaperUrl) { $base.Wallpaper.Url = $p.WallpaperUrl }
    # Háttérkép a gépről: a pendrive-ra kerül (config\wallpaper.<kiterjesztés>), és ez nyer az URL-lel szemben
    if ($p.WallpaperFile) {
        $wpSrc = [string]$p.WallpaperFile
        if (-not (Test-Path -LiteralPath $wpSrc)) { throw "Nincs meg a hatterkep: $wpSrc" }
        $wpExt = [IO.Path]::GetExtension($wpSrc).ToLowerInvariant()
        if ($wpExt -notin @('.jpg', '.jpeg', '.png', '.bmp')) { throw "A hatterkep csak jpg, png vagy bmp lehet: $wpSrc" }
        Copy-Item -LiteralPath $wpSrc -Destination (Join-Path $cfgDir "wallpaper$wpExt") -Force
        $base.Wallpaper.File = "config\wallpaper$wpExt"
        $base.Wallpaper.Url = ''
        Write-BuildStep "Hatterkep: $(Split-Path -Leaf $wpSrc)"
    }
    $base.Office.Enabled = [bool]$p.Office.Enabled
    if (-not $p.Printer.Canon) { $base.ManualInstallers = @() }
    # A saját scriptek kiválasztott, sorrendezett listája (a GUI állítja). Üres = egyik sem fut.
    $base.CustomScripts.Order = @($p.CustomScripts)
    # Energiaséma (a GUI "Rendszer" füle) – pontosan ezt alkalmazza a setup
    if ($p.Power) {
        $base.Power = @{
            Plan      = [string]$p.Power.Plan
            MonitorAC = [int]$p.Power.MonitorAC
            SleepAC   = [int]$p.Power.SleepAC
            MonitorDC = [int]$p.Power.MonitorDC
            SleepDC   = [int]$p.Power.SleepDC
        }
    }
    # Laptop: kijelző frekvencia az áramforrás szerint
    if ($p.RefreshRate) {
        $base.RefreshRate = @{ Enabled = [bool]$p.RefreshRate.Enabled; AC = [int]$p.RefreshRate.AC; DC = [int]$p.RefreshRate.DC }
    }
    # Windows Update
    if ($p.WindowsUpdate) {
        $base.WindowsUpdate.Enabled = [bool]$p.WindowsUpdate.Enabled
        $base.WindowsUpdate.AtStart = [bool]$p.WindowsUpdate.AtStart
        $base.WindowsUpdate.MaxPasses = [int]$p.WindowsUpdate.MaxPasses
    }
    # VS Code bővítmények
    if ($null -ne $p.VsCodeExtensions) { $base.VsCodeExtensions = @(@($p.VsCodeExtensions) | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    # Start menü és tálca (a GUI "Start és tálca" füle)
    if ($p.Pins) {
        $base.Pins = @{
            TaskbarReplace = [bool]$p.Pins.TaskbarReplace
            Items          = @(@($p.Pins.Items) | Where-Object { $_ -and $_.Name } | ForEach-Object {
                @{ Name = [string]$_.Name; Kind = [string]$_.Kind; Link = [string]$_.Link; AppId = [string]$_.AppId; Start = [bool]$_.Start; Taskbar = [bool]$_.Taskbar }
            })
        }
    }
    # Indítópult
    if ($null -ne $p.StartupApps) {
        $base.StartupApps = @(@($p.StartupApps) | Where-Object { $_ -and $_.Name } | ForEach-Object {
            @{ Name = [string]$_.Name; Enabled = [bool]$_.Enabled; Location = [string]$_.Location; Command = [string]$_.Command }
        })
    }
    # Tailscale: a kulcs külön fájlba kerül (a setup használat után törli a gépről)
    $tsKey = ''
    if ($p.Tailscale) { $tsKey = ([string]$p.Tailscale.AuthKey).Trim() }
    $base.Tailscale = @{
        Enabled    = [bool]$tsKey
        Unattended = $(if ($p.Tailscale) { [bool]$p.Tailscale.Unattended } else { $true })
        ExtraArgs  = $(if ($p.Tailscale) { [string]$p.Tailscale.ExtraArgs } else { '' })
    }
    if ($tsKey) {
        [IO.File]::WriteAllText((Join-Path $cfgDir 'tailscale-authkey.txt'), $tsKey, (New-Object System.Text.UTF8Encoding($false)))
    }
    # Windows-beállítások és eltávolítandó appok (a GUI "Windows" füle) -> debloat.json
    if ($p.Debloat) {
        $dj = Get-Content -Path (Join-Path $RepoRoot 'config\debloat.json') -Raw -Encoding UTF8 | ConvertFrom-Json
        $dj.Apps = @(@($p.Debloat.Apps) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $dj.Tweaks = @(@($p.Debloat.Tweaks) | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Value = $true; Name = [string]$_ } })
        [IO.File]::WriteAllText((Join-Path $cfgDir 'debloat.json'), ($dj | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
    }
    # Git és GitHub (a GUI "Git és GitHub" füle)
    if ($p.Git) {
        $cloneDir = [string]$p.Git.CloneDir
        if (-not $cloneDir) { $cloneDir = '%USERPROFILE%\repositories' }
        $base.Git = @{
            Name     = [string]$p.Git.Name
            Email    = [string]$p.Git.Email
            CloneDir = $cloneDir
            Repos    = @(@($p.Git.Repos) | ForEach-Object { ConvertTo-GitUrl -Repo $_ -Method ([string]$p.Git.Method) -User ([string]$p.Git.User) } | Where-Object { $_ })
        }
    }

    $header = "# ============================================================`r`n" +
              "# A grafikus konfiguratorral (Build-WinSetupUSB.ps1) generalt beallitasok.`r`n" +
              "# Kezzel is szerkesztheto; a kommentek a generalaskor elvesznek.`r`n" +
              "# ============================================================`r`n"
    $psd1 = $header + (ConvertTo-Psd1 $base)
    $setupPsd1Path = Join-Path $cfgDir 'setup.psd1'
    [IO.File]::WriteAllText($setupPsd1Path, $psd1, (New-Object System.Text.UTF8Encoding($true)))
    $null = Import-PowerShellDataFile -Path $setupPsd1Path   # ellenőrzés: tényleg beolvasható-e

    # office.xml
    $officeXml = New-OfficeXml -Product $p.Office.Product -Channel $p.Office.Channel -Languages @($p.Office.Languages) -SelectedApps @($p.Office.Apps)
    [IO.File]::WriteAllText((Join-Path $cfgDir 'office.xml'), $officeXml, (New-Object System.Text.UTF8Encoding($false)))

    # autounattend.xml a sablonból (fióknév + jelszó behelyettesítve, XML-escape-elve)
    $tpl = Get-Content -Path $templatePath -Raw -Encoding UTF8
    $accName = [System.Security.SecurityElement]::Escape([string]$p.AccountName)
    $accPass = [System.Security.SecurityElement]::Escape([string]$p.AccountPassword)
    $tpl = $tpl.Replace('{{ACCOUNT_NAME}}', $accName).Replace('{{ACCOUNT_PASSWORD}}', $accPass)
    # Gépnév: üres = '*' (a Windows véletlen nevet ad)
    $compName = ([string]$p.ComputerName).Trim()
    if (-not $compName) { $compName = '*' }
    elseif ($compName.Length -gt 15 -or $compName -notmatch '^[A-Za-z0-9-]+$' -or $compName -match '^[0-9]+$' -or $compName -match '^-|-$') {
        throw "Ervenytelen gepnev: $compName (max. 15 karakter, betu/szam/kotojel, nem lehet csak szam)"
    }
    $tpl = $tpl.Replace('{{COMPUTER_NAME}}', [System.Security.SecurityElement]::Escape($compName))
    # Wi-Fi: üres SSID = nincs automatikus Wi-Fi (a telepítő kérdezi)
    $wifiFile = ''; $wifiSpec = ''
    if ($p.Wifi -and ([string]$p.Wifi.Ssid).Trim()) {
        $w = New-WifiUnattendParts -Ssid ([string]$p.Wifi.Ssid).Trim() -Password ([string]$p.Wifi.Password) -Auth ([string]$p.Wifi.Auth) -Hidden ([bool]$p.Wifi.Hidden)
        $wifiFile = $w.File; $wifiSpec = $w.Specialize
        Write-BuildStep "Wi-Fi profil: $(([string]$p.Wifi.Ssid).Trim())"
    }
    $tpl = $tpl.Replace('{{WIFI_FILE}}', $wifiFile).Replace('{{WIFI_SPECIALIZE}}', $wifiSpec)
    [void][xml]$tpl   # érvényes XML-e
    $unattendPath = Join-Path $stage 'autounattend.xml'
    [IO.File]::WriteAllText($unattendPath, $tpl, (New-Object System.Text.UTF8Encoding($false)))

    $bundle = [pscustomobject]@{ Payload = $payload; Unattend = $unattendPath }

    if ($Mode -eq 'TestIso') {
        # ============================================================
        # 3) Teszt: ugyanez a személyre szabás teszt ISO-n, Hyper-V VM-ben (pendrive nélkül)
        # ============================================================
        Write-BuildStep 'Hyper-V teszt inditasa ezzel a szemelyre szabassal...'
        $hvArgs = @{ PayloadRoot = $stage }
        if ($winIso -and (Test-Path $winIso)) { $hvArgs.WindowsIso = $winIso }
        & (Join-Path $PSScriptRoot 'Start-HyperVTest.ps1') @hvArgs
    } elseif ($Mode -eq 'PersonalizationOnly') {
        # ============================================================
        # 3) Csak a személyre szabás cseréje a kész pendrive-on
        # ============================================================
        $needBytes = (Get-FolderBytes $payload) + (Get-Item $unattendPath).Length
        $oldBytes = Get-FolderBytes (Join-Path $usbRoot 'windows-setup')
        $oldUnattend = Join-Path $usbRoot 'autounattend.xml'
        if (Test-Path $oldUnattend) { $oldBytes += (Get-Item $oldUnattend).Length }
        $freeBytes = [long](Get-Volume -DriveLetter $usbRoot[0]).SizeRemaining
        if ($needBytes -gt ($freeBytes + $oldBytes - 1MB)) {
            throw ("Nincs eleg hely a pendrive-on: ~{0} MB kell, ~{1} MB all rendelkezesre." -f [math]::Round($needBytes / 1MB), [math]::Round(($freeBytes + $oldBytes) / 1MB))
        }
        Write-BuildStep "Szemelyre szabas masolasa: $usbRoot ..."
        Copy-PayloadToUsb -UsbRoot $usbRoot -Bundle $bundle
        Write-Host ''
        Write-Host '  ====================  KESZ  ====================' -ForegroundColor Green
        Write-Host "  A beallitasok frissultek a(z) $usbRoot pendrive-on. A Windows valtozatlan." -ForegroundColor Green
        Write-Host '  ===============================================' -ForegroundColor Green
    } else {
        # ============================================================
        # 3) Windows ISO csatolása (teljes mód)
        # ============================================================
        Write-BuildStep "Windows ISO csatolasa: $winIso"
        $mount = Mount-DiskImage -ImagePath $winIso -PassThru
        $isoLetter = ($mount | Get-Volume).DriveLetter
        if (-not $isoLetter) { throw 'Nem sikerult csatolni a Windows ISO-t.' }
        $isoRoot = "${isoLetter}:"
        try {
            if (-not (Test-Path (Join-Path $isoRoot 'sources'))) { throw 'A megadott ISO nem Windows telepito (nincs \sources mappa).' }

            # Elfér-e a Windows a pendrive-on? Ha nem, a nagy install.wim-et recovery esd-re tömörítjük.
            $fatCap = $disk.Size
            if ($disk.Size -gt 32GB) { $fatCap = 32GB }           # a FAT32 particio max ekkora lesz
            $usableBytes = [long]($fatCap * 0.97)                 # FAT32 overhead ráhagyás
            $srcWim = Join-Path $isoRoot 'sources\install.wim'
            $srcEsd = Join-Path $isoRoot 'sources\install.esd'
            $srcImg = if (Test-Path $srcWim) { $srcWim } elseif (Test-Path $srcEsd) { $srcEsd } else { $null }
            $contentBytes = (Get-ChildItem -Path "$isoRoot\" -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
            $imgBytes = if ($srcImg) { (Get-Item $srcImg).Length } else { 0 }
            $nonImgBytes = $contentBytes - $imgBytes

            $placeImage = $srcImg                                 # melyik kép-fájlt tesszük a pendrive-ra
            $placeIsEsd = ($srcImg -and $srcImg -eq $srcEsd)
            if ($srcImg -and (($nonImgBytes + $imgBytes) -gt $usableBytes)) {
                Write-BuildWarn ("A Windows nem fer el egyben (~{0} GB kell, ~{1} GB a hely). Tomoritem (install.esd, recovery) - ez par perc..." -f [math]::Round(($nonImgBytes + $imgBytes) / 1GB, 1), [math]::Round($fatCap / 1GB, 1))
                $esdTmp = Join-Path $stage 'install.esd'
                if (Test-Path $esdTmp) { Remove-Item $esdTmp -Force }
                $pro = Get-WimIndexInfo -ImageFile $srcImg | Where-Object { $_.Name -eq 'Windows 11 Pro' } | Select-Object -First 1
                if ($pro) {
                    Write-BuildStep "Csak a(z) '$($pro.Name)' kiadas tomoritese (index $($pro.Index))..."
                    $d = Start-Process dism.exe -ArgumentList @('/English', '/Export-Image', "/SourceImageFile:`"$srcImg`"", "/SourceIndex:$($pro.Index)", "/DestinationImageFile:`"$esdTmp`"", '/Compress:recovery') -Wait -PassThru -NoNewWindow
                    if ($d.ExitCode -ne 0) { throw "A Windows-kep tomoritese sikertelen (dism exit $($d.ExitCode))." }
                } else {
                    Write-BuildStep 'Minden kiadas tomoritese (nincs kulon Windows 11 Pro kiadas)...'
                    foreach ($ix in (Get-WimIndexInfo -ImageFile $srcImg)) {
                        $d = Start-Process dism.exe -ArgumentList @('/English', '/Export-Image', "/SourceImageFile:`"$srcImg`"", "/SourceIndex:$($ix.Index)", "/DestinationImageFile:`"$esdTmp`"", '/Compress:recovery') -Wait -PassThru -NoNewWindow
                        if ($d.ExitCode -ne 0) { throw "A Windows-kep tomoritese sikertelen (dism exit $($d.ExitCode))." }
                    }
                }
                $imgBytes = (Get-Item $esdTmp).Length
                if (($nonImgBytes + $imgBytes) -gt $usableBytes) {
                    throw ("A pendrive akkor is tul kicsi, ha tomoritjuk: ~{0} GB kell, ~{1} GB a hely." -f [math]::Round(($nonImgBytes + $imgBytes) / 1GB, 1), [math]::Round($fatCap / 1GB, 1))
                }
                $placeImage = $esdTmp; $placeIsEsd = $true
            }

            # ============================================================
            # 4) USB formázása (GPT + FAT32, UEFI boot)
            # ============================================================
            Write-BuildStep 'USB formazasa (GPT, FAT32)...'
            Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue | Remove-Partition -Confirm:$false -ErrorAction SilentlyContinue
            Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction SilentlyContinue
            Initialize-Disk -Number $DiskNumber -PartitionStyle GPT -ErrorAction SilentlyContinue
            if ((Get-Disk -Number $DiskNumber).PartitionStyle -ne 'GPT') {
                Set-Disk -Number $DiskNumber -PartitionStyle GPT
            }
            # FAT32 a Windows format-tal max 32 GB; nagyobb sticken 32 GB-os partíciót csinálunk (a Windowsnak bőven elég)
            $maxFat = 32GB
            if ($disk.Size -le $maxFat) {
                $part = New-Partition -DiskNumber $DiskNumber -UseMaximumSize -AssignDriveLetter
            } else {
                Write-BuildWarn "A meghajto > 32 GB; a telepitohoz egy 32 GB-os FAT32 particiot hozok letre, a tobbi szabadon marad."
                $part = New-Partition -DiskNumber $DiskNumber -Size $maxFat -AssignDriveLetter
            }
            Start-Sleep -Seconds 1
            Format-Volume -Partition $part -FileSystem FAT32 -NewFileSystemLabel 'WINSETUP' -Confirm:$false | Out-Null
            $usb = "$($part.DriveLetter):"
            Write-BuildStep "USB kesz: $usb"

            # ============================================================
            # 5) ISO tartalom másolása (a nagy install.wim nélkül), majd WIM szétvágás
            # ============================================================
            Write-BuildStep 'Windows fajlok masolasa (par perc)...'
            # install.wim/esd kihagyva; ezeket kulon kezeljuk a 4 GB-os FAT32 limit miatt
            $rc = Start-Process robocopy.exe -ArgumentList @("$isoRoot\", "$usb\", '/E', '/XF', 'install.wim', 'install.esd', '/R:2', '/W:2', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') -Wait -PassThru -WindowStyle Hidden
            if ($rc.ExitCode -ge 8) { throw "A fajlok masolasa sikertelen (robocopy exit $($rc.ExitCode))." }

            if ($placeImage) {
                $destName = if ($placeIsEsd) { 'install.esd' } else { 'install.wim' }
                $sizeMB = (Get-Item $placeImage).Length / 1MB
                if ($sizeMB -gt 3800) {
                    Write-BuildStep "$destName ($([math]::Round($sizeMB)) MB) szetvagasa (FAT32 4 GB-os limit)..."
                    $swm = Join-Path $usb 'sources\install.swm'
                    $d = Start-Process dism.exe -ArgumentList @('/English', '/Split-Image', "/ImageFile:`"$placeImage`"", "/SWMFile:`"$swm`"", '/FileSize:3800') -Wait -PassThru -NoNewWindow
                    if ($d.ExitCode -ne 0) { throw "A kep szetvagasa sikertelen (dism exit $($d.ExitCode))." }
                } else {
                    Copy-Item -Path $placeImage -Destination (Join-Path $usb "sources\$destName") -Force
                }
            }

            # ============================================================
            # 6) autounattend.xml + windows-setup a pendrive gyökerébe
            # ============================================================
            Write-BuildStep 'autounattend.xml es a windows-setup mappa masolasa...'
            Copy-PayloadToUsb -UsbRoot $usb -Bundle $bundle
        } finally {
            Dismount-DiskImage -ImagePath $winIso -ErrorAction SilentlyContinue | Out-Null
        }

        Write-Host ''
        Write-Host '  ====================  KESZ  ====================' -ForegroundColor Green
        Write-Host "  A pendrive ($usb) kesz. Dugd be a cel gepbe, es bootolj rola." -ForegroundColor Green
        Write-Host '  A "Press any key to boot from CD or DVD" NEM jelenik meg USB-rol;' -ForegroundColor Green
        Write-Host '  a boot menubol valaszd az USB-t (UEFI), es a telepites maga vegigmegy.' -ForegroundColor Green
        Write-Host '  ===============================================' -ForegroundColor Green
    }
} finally {
    Remove-Item -Path $stage -Recurse -Force -ErrorAction SilentlyContinue
}
