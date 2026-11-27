<#
.SYNOPSIS
    Bootolható, személyre szabott Windows 11 telepítő pendrive készítése egy profil alapján.

.DESCRIPTION
    Ezt general-ban a grafikus konfigurátor (tools\Build-WinSetupUSB.ps1) hívja meg, de kézzel is
    futtatható. A profil (JSON) alapján:
      1. legenerálja a windows-setup payloadot (config\setup.psd1, office.xml, autounattend.xml),
      2. LETÖRLI a kiválasztott USB-meghajtót, FAT32-re formázza (GPT, UEFI boot),
      3. rámásolja a Windows ISO tartalmát (a nagy install.wim-et install.swm-ekre vágva),
      4. rámásolja az autounattend.xml-t és a windows-setup mappát.
    Utána a pendrive bedugva, róla bootolva végigviszi a teljes személyre szabott telepítést.

    FIGYELEM: a kiválasztott meghajtó MINDEN adata elveszik. Csak USB-meghajtót fogad el.

.PARAMETER ProfilePath
    A konfigurátor által kiírt profil (JSON).

.PARAMETER DiskNumber
    A cél USB-meghajtó lemezszáma (Get-Disk). A konfigurátor adja meg.

.PARAMETER Force
    Kihagyja a gépelős megerősítést (a GUI NEM adja meg; kézi futtatásnál sem ajánlott).
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ProfilePath,
    [Parameter(Mandatory)][int]$DiskNumber,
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

# ============================================================
# 0) Előfeltételek
# ============================================================
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Rendszergazdakent futtasd.' }
if (-not (Test-Path $ProfilePath)) { throw "Nincs meg a profil: $ProfilePath" }
$p = Get-Content -Path $ProfilePath -Raw -Encoding UTF8 | ConvertFrom-Json

$winIso = $p.WindowsIso
if (-not $winIso -or -not (Test-Path $winIso)) { throw "Nincs meg a Windows ISO: $winIso" }
$templatePath = Join-Path $RepoRoot 'config\autounattend.template.xml'
if (-not (Test-Path $templatePath)) { throw "Nincs meg az autounattend sablon: $templatePath" }

# ============================================================
# 1) A cél USB ellenőrzése + megerősítés
# ============================================================
$disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
if ($disk.BusType -ne 'USB') { throw "Biztonsagi okbol csak USB-meghajtora irok. A(z) $DiskNumber. lemez busza: $($disk.BusType)." }
if ($disk.IsBoot -or $disk.IsSystem) { throw 'A kivalasztott lemez rendszer-/boot-lemez. Megszakitva.' }

$sizeGb = [math]::Round($disk.Size / 1GB, 1)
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

# ============================================================
# 2) Payload összeállítása (windows-setup mappa + autounattend.xml)
# ============================================================
$stage = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-usb-' + [guid]::NewGuid().ToString('N'))
$payload = Join-Path $stage 'windows-setup'
New-Item -ItemType Directory -Path $payload -Force | Out-Null
try {
    Write-BuildStep 'Payload osszeallitasa...'
    foreach ($item in 'setup.ps1', 'bootstrap.ps1', 'start.bat', 'lib', 'custom') {
        $src = Join-Path $RepoRoot $item
        if (Test-Path $src) { Copy-Item -Path $src -Destination $payload -Recurse -Force }
    }
    # Felhasználói fájlok (pl. .ssh) a payload\userfiles mappába – a kész gép %USERPROFILE%-jába kerülnek
    if ($p.UserFolders -and @($p.UserFolders).Count -gt 0) {
        $ufDir = Join-Path $payload 'userfiles'
        New-Item -ItemType Directory -Path $ufDir -Force | Out-Null
        foreach ($src in @($p.UserFolders)) {
            if (Test-Path $src) {
                Copy-Item -Path $src -Destination (Join-Path $ufDir (Split-Path -Leaf $src)) -Recurse -Force
                Write-BuildStep "Felhasznaloi mappa hozzaadva: $src"
            }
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
    $base.Office.Enabled = [bool]$p.Office.Enabled
    if (-not $p.Printer.Canon) { $base.ManualInstallers = @() }
    # A saját scriptek kiválasztott, sorrendezett listája (a GUI állítja). Üres = egyik sem fut.
    $base.CustomScripts.Order = @($p.CustomScripts)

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
    [void][xml]$tpl   # érvényes XML-e
    $unattendPath = Join-Path $stage 'autounattend.xml'
    [IO.File]::WriteAllText($unattendPath, $tpl, (New-Object System.Text.UTF8Encoding($false)))

    # ============================================================
    # 3) Windows ISO csatolása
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
        Copy-Item -Path $unattendPath -Destination (Join-Path $usb 'autounattend.xml') -Force
        $rc2 = Start-Process robocopy.exe -ArgumentList @("$payload", "$usb\windows-setup", '/E', '/R:2', '/W:2', '/NFL', '/NDL', '/NJH', '/NJS', '/NP') -Wait -PassThru -WindowStyle Hidden
        if ($rc2.ExitCode -ge 8) { throw "A windows-setup mappa masolasa sikertelen (robocopy exit $($rc2.ExitCode))." }
    } finally {
        Dismount-DiskImage -ImagePath $winIso -ErrorAction SilentlyContinue | Out-Null
    }

    Write-Host ''
    Write-Host '  ====================  KESZ  ====================' -ForegroundColor Green
    Write-Host "  A pendrive ($usb) kesz. Dugd be a cel gepbe, es bootolj rola." -ForegroundColor Green
    Write-Host '  A "Press any key to boot from CD or DVD" NEM jelenik meg USB-rol;' -ForegroundColor Green
    Write-Host '  a boot menubol valaszd az USB-t (UEFI), es a telepites maga vegigmegy.' -ForegroundColor Green
    Write-Host '  ===============================================' -ForegroundColor Green
} finally {
    Remove-Item -Path $stage -Recurse -Force -ErrorAction SilentlyContinue
}
