# ============================================================
# WinSetup segédmodul – a setup.ps1 és a tools\ scriptek használják
# Windows PowerShell 5.1 kompatibilis (nincs ?:, ??, -Parallel stb.)
# ============================================================

# Modulon belül a hibák legyenek megszakítók (a hívó $ErrorActionPreference-e nem öröklődik a modulba)
$ErrorActionPreference = 'Stop'

$script:LogFile = $null
$script:State = $null
$script:StatePath = $null
$script:Results = New-Object System.Collections.Generic.List[object]

# ------------------------------------------------------------
# Naplózás
# ------------------------------------------------------------
function Initialize-SetupLog {
    param([Parameter(Mandatory)][string]$Path)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $script:LogFile = $Path
}

function Write-SetupLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('INFO', 'OK', 'WARN', 'ERROR', 'SKIP')][string]$Level = 'INFO'
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    $color = switch ($Level) { 'OK' { 'Green' } 'WARN' { 'Yellow' } 'ERROR' { 'Red' } 'SKIP' { 'DarkGray' } default { 'Gray' } }
    Write-Host $line -ForegroundColor $color
    if ($script:LogFile) { Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 }
}

# %ProgramData%, %USERPROFILE% stb. kibontása a configban megadott utakban
function Expand-SetupPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
    return [Environment]::ExpandEnvironmentVariables($Path)
}

# ------------------------------------------------------------
# Állapot (melyik lépés kész) – így újraindítás / újrafuttatás után
# a kész lépéseket kihagyja
# ------------------------------------------------------------
function Initialize-SetupState {
    param([Parameter(Mandatory)][string]$Path)
    $script:StatePath = $Path
    $script:State = @{}
    if (Test-Path $Path) {
        try {
            $raw = Get-Content -Path $Path -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $raw.PSObject.Properties) { $script:State[$p.Name] = $p.Value }
        } catch {
            Write-SetupLog "Serult state.json, elolrol kezdem: $($_.Exception.Message)" 'WARN'
            $script:State = @{}
        }
    }
}

function Save-SetupState {
    ($script:State | ConvertTo-Json -Depth 5) | Set-Content -Path $script:StatePath -Encoding UTF8
}

function Get-SetupStateValue {
    param([string]$Key)
    if ($script:State.ContainsKey($Key)) { return $script:State[$Key] }
    return $null
}

function Set-SetupStateValue {
    param([string]$Key, $Value)
    $script:State[$Key] = $Value
    Save-SetupState
}

function Test-StepDone {
    param([string]$Name)
    return ($script:State.ContainsKey("step:$Name") -and $script:State["step:$Name"] -eq 'done')
}

# Egy lépés futtatása: ha már kész, kihagyja; hibánál naplóz és megy tovább.
# A scriptblock visszatérhet 'SKIP: indok' stringgel, ha szándékosan kihagy valamit.
function Invoke-SetupStep {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Action,
        [switch]$AlwaysRun
    )
    if (-not $AlwaysRun -and (Test-StepDone $Name)) {
        Write-SetupLog "$Name - mar kesz, kihagyva" 'SKIP'
        $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'korabban kesz'; Detail = '' })
        return
    }
    Write-SetupLog ">>> $Name"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $out = & $Action
        $skip = @($out) | Where-Object { $_ -is [string] -and $_ -like 'SKIP:*' } | Select-Object -First 1
        if ($skip) {
            $reason = $skip.Substring(5).Trim()
            Write-SetupLog "$Name - kihagyva: $reason" 'SKIP'
            $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'kihagyva'; Detail = $reason })
        } else {
            Write-SetupLog ("{0} - kesz ({1:n0} mp)" -f $Name, $sw.Elapsed.TotalSeconds) 'OK'
            $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'OK'; Detail = '' })
        }
        $script:State["step:$Name"] = 'done'
        Save-SetupState
    } catch {
        $msg = $_.Exception.Message
        Write-SetupLog "$Name - HIBA: $msg" 'ERROR'
        $script:Results.Add([pscustomobject]@{ Step = $Name; Status = 'HIBA'; Detail = (Get-ShortMessage $msg) })
    }
}

# Eredmény rögzítése futtatás nélkül (pl. ha egy előfeltétel hiányzik)
function Add-SetupResult {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Status, [string]$Detail = '')
    $script:Results.Add([pscustomobject]@{ Step = $Name; Status = $Status; Detail = $Detail })
}

# Az összefoglalóba csak a hibaüzenet első sora kerül (a teljes szöveg a naplóban van)
function Get-ShortMessage {
    param([string]$Message, [int]$Max = 160)
    $first = @($Message -split "`r?`n" | Where-Object { $_.Trim() }) | Select-Object -First 1
    if (-not $first) { return '' }
    $first = $first.Trim()
    if ($first.Length -gt $Max) { $first = $first.Substring(0, $Max - 3) + '...' }
    return $first
}

function Get-SetupResults { return $script:Results }

# ------------------------------------------------------------
# Letöltés (progress bar nélkül – PS 5.1-ben az a fő lassító)
# ------------------------------------------------------------
function Invoke-SetupDownload {
    param(
        [Parameter(Mandatory)][string]$Url,
        [Parameter(Mandatory)][string]$OutFile,
        [int]$Retries = 3
    )
    $dir = Split-Path -Parent $OutFile
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        for ($i = 1; $i -le $Retries; $i++) {
            try {
                Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' -TimeoutSec 900
                if ((Test-Path $OutFile) -and (Get-Item $OutFile).Length -gt 0) {
                    $mb = [math]::Round((Get-Item $OutFile).Length / 1MB, 1)
                    Write-SetupLog "Letoltve: $Url ($mb MB)"
                    return $OutFile
                }
                throw 'ures fajl'
            } catch {
                if ($i -eq $Retries) { throw "Letoltes sikertelen ($Url): $($_.Exception.Message)" }
                Write-SetupLog "Letoltes hiba ($i/$Retries), ujraprobalom: $($_.Exception.Message)" 'WARN'
                Start-Sleep -Seconds (5 * $i)
            }
        }
    } finally {
        $ProgressPreference = $old
    }
}

function Wait-Internet {
    param([int]$TimeoutSeconds = 600)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri 'https://github.com' -Method Head -UseBasicParsing -TimeoutSec 10
            if ($r.StatusCode -lt 500) { return $true }
        } catch { }
        Write-SetupLog 'Nincs internet, varok...' 'WARN'
        Start-Sleep -Seconds 10
    }
    return $false
}

# ------------------------------------------------------------
# Telepítők futtatása
# ------------------------------------------------------------
# 0 = siker, 3010 / 1641 = siker, újraindítás kell
$script:SuccessExitCodes = @(0, 3010, 1641)

# Folyamat indítása és várakozás CSAK erre a folyamatra.
# (A Start-Process -Wait a gyerekfolyamatokat is megvárja: ha egy telepítő a végén
#  elindítja a programot – pl. tálcaikon –, a setup örökre ott ragadna.)
function Start-SetupProcess {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        $ArgumentList,
        [string]$WorkingDirectory,
        [switch]$NoNewWindow,
        [ValidateSet('Normal', 'Minimized', 'Hidden', 'Maximized')][string]$WindowStyle,
        [int]$TimeoutMinutes = 60,
        [string]$RedirectStandardError,
        [string]$RedirectStandardOutput
    )
    $params = @{ FilePath = $FilePath; PassThru = $true }
    if ($ArgumentList) { $params.ArgumentList = $ArgumentList }
    if ($RedirectStandardError) { $params.RedirectStandardError = $RedirectStandardError }
    if ($RedirectStandardOutput) { $params.RedirectStandardOutput = $RedirectStandardOutput }
    if ($WorkingDirectory) { $params.WorkingDirectory = $WorkingDirectory }
    if ($NoNewWindow) { $params.NoNewWindow = $true }
    elseif ($WindowStyle) { $params.WindowStyle = $WindowStyle }
    $p = Start-Process @params
    $null = $p.Handle   # enélkül PS 5.1-ben az ExitCode üres maradhat
    if (-not $p.WaitForExit($TimeoutMinutes * 60 * 1000)) {
        throw ("{0}: nem fejezodott be {1} perc alatt" -f (Split-Path -Leaf $FilePath), $TimeoutMinutes)
    }
    return $p
}

function Invoke-Installer {
    param(
        [Parameter(Mandatory)][string]$FilePath,
        [string]$Arguments = '',
        [string]$WorkingDirectory
    )
    $p = Start-SetupProcess -FilePath $FilePath -ArgumentList $Arguments -WorkingDirectory $WorkingDirectory
    if ($script:SuccessExitCodes -notcontains $p.ExitCode) {
        throw ("{0} exit code: {1} (0x{2:X8})" -f (Split-Path -Leaf $FilePath), $p.ExitCode, $p.ExitCode)
    }
    if ($p.ExitCode -ne 0) { Write-SetupLog "$(Split-Path -Leaf $FilePath): ujrainditas szukseges (exit $($p.ExitCode))" 'WARN' }
    return $p.ExitCode
}

function Test-PendingReboot {
    $keys = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
    )
    foreach ($k in $keys) { if (Test-Path $k) { return $true } }
    return $false
}

# ------------------------------------------------------------
# PowerShell Gallery modulok (NuGet provider + megbízható PSGallery)
# ------------------------------------------------------------
function Install-GalleryModule {
    param([Parameter(Mandatory)][string]$Name)
    if (Get-Module -ListAvailable -Name $Name) { Import-Module $Name -Force; return }
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
    }
    if ((Get-PSRepository -Name PSGallery).InstallationPolicy -ne 'Trusted') {
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
    }
    Install-Module -Name $Name -Force -Scope AllUsers -AllowClobber
    Import-Module $Name -Force
}

# ------------------------------------------------------------
# winget
# ------------------------------------------------------------
function Get-WingetExe {
    $cmd = Get-Command winget.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
    if ($pkg) {
        $exe = Join-Path $pkg.InstallLocation 'winget.exe'
        if (Test-Path $exe) { return $exe }
    }
    return $null
}

# A winget verziója, ha a winget.exe ténylegesen működik; különben $null
function Get-WingetVersion {
    param([string]$Exe)
    if (-not $Exe) { return $null }
    try {
        $v = (& $Exe --version | Out-String).Trim()
        if ($LASTEXITCODE -eq 0 -and $v -match '^v?\d+\.\d+') { return $v }
    } catch { }
    return $null
}

# A winget (App Installer) frissítése / javítása a Microsoft.WinGet.Client modullal.
# Friss gépen gyakori a 0x80073D02 ("az erőforrás használatban van"): ilyenkor a háttérben
# futó winget folyamatokat leállítja, vár, és újrapróbálja.
function Update-WingetClient {
    param([int]$Attempts = 3)
    # A telepítés folyamatjelzője különben a konzol tetején ragad (akkor is, ha már rég kész)
    $ProgressPreference = 'SilentlyContinue'
    Install-GalleryModule -Name Microsoft.WinGet.Client
    for ($i = 1; $i -le $Attempts; $i++) {
        Get-Process -Name 'winget', 'WindowsPackageManagerServer' -ErrorAction SilentlyContinue |
            Stop-Process -Force -ErrorAction SilentlyContinue
        try {
            # A kimenetet naplózzuk, hogy ne keveredjen a függvény visszatérési értékébe
            $out = Repair-WinGetPackageManager -AllUsers -Latest -Force | Out-String
            if ($out.Trim()) { Write-SetupLog "Repair-WinGetPackageManager: $($out.Trim())" }
            return $true
        } catch {
            Write-SetupLog ("winget frissites/javitas sikertelen ({0}/{1}): {2}" -f $i, $Attempts, (Get-ShortMessage $_.Exception.Message)) 'WARN'
            if ($i -lt $Attempts) { Start-Sleep -Seconds 30 }
        }
    }
    return $false
}

# Ha a gépen lévő winget működik, azt használja: a frissítés csak "jó, ha sikerül",
# a hibája nem állítja meg a programok telepítését. Ha nem működik, javítja (3 kísérlet).
function Initialize-Winget {
    $ver = Get-WingetVersion (Get-WingetExe)
    $attempts = 3
    if ($ver) {
        Write-SetupLog "winget elerheto ($ver), frissitesi kiserlet..."
        $attempts = 1
    } else {
        Write-SetupLog 'winget nem elerheto vagy nem mukodik, javitas...' 'WARN'
    }
    try { [void](Update-WingetClient -Attempts $attempts) }
    catch { Write-SetupLog "winget frissites hiba: $(Get-ShortMessage $_.Exception.Message)" 'WARN' }

    for ($i = 0; $i -lt 30; $i++) {
        $exe = Get-WingetExe
        $ver = Get-WingetVersion $exe
        if ($ver) {
            & $exe source update --disable-interactivity | Out-Null
            Write-SetupLog "winget: $exe ($ver)"
            return $exe
        }
        Start-Sleep -Seconds 10
    }
    throw 'A winget nem erheto el (a javitas utan sem).'
}

function Test-WingetPackageInstalled {
    param([Parameter(Mandatory)][string]$Winget, [Parameter(Mandatory)][string]$Id)
    & $Winget list --id $Id --exact --accept-source-agreements --disable-interactivity | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Install-WingetPackage {
    param(
        [Parameter(Mandatory)][string]$Winget,
        [Parameter(Mandatory)][string]$Id,
        [string]$Override
    )
    if (Test-WingetPackageInstalled -Winget $Winget -Id $Id) { return 'SKIP: mar telepitve' }
    $wingetArgs = @('install', '--id', $Id, '--exact', '--source', 'winget', '--silent',
        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Override) { $wingetArgs += @('--override', ('"{0}"' -f ($Override -replace '"', '\"'))) }
    # A winget közvetlenül a konzolra ír (nem csövön át), és csak a winget.exe végét várjuk meg.
    # Így nem akad meg, ha a telepítő a végén elindít egy programot, és a folyamatjelző is
    # helyesen jelenik meg (nem soronként és nem kódolási szemétként).
    $p = Start-SetupProcess -FilePath $Winget -ArgumentList $wingetArgs -NoNewWindow -TimeoutMinutes 90
    $code = $p.ExitCode
    if ($code -ne 0) {
        # Néhány kód (pl. "újraindítás kell a befejezéshez") valójában sikeres telepítést jelent,
        # ezért a kód helyett azt nézzük, hogy fent van-e.
        if (Test-WingetPackageInstalled -Winget $Winget -Id $Id) {
            Write-SetupLog ("{0}: exit 0x{1:X8}, de telepitve van" -f $Id, $code) 'WARN'
            return
        }
        throw ("winget install {0} sikertelen: 0x{1:X8}" -f $Id, $code)
    }
}

# ------------------------------------------------------------
# Parancsikon célja: ha a megadott úton nincs, a szokásos telepítési helyeken
# keresi az exe-t név alapján (a winget néha más mappába telepít)
# ------------------------------------------------------------
function Resolve-ShortcutTarget {
    param([Parameter(Mandatory)][string]$Target)
    if (Test-Path $Target) { return $Target }
    $name = Split-Path -Leaf $Target
    $roots = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),
        (Join-Path $env:ProgramFiles 'WinGet\Packages'),
        $env:ProgramFiles,
        ${env:ProgramFiles(x86)},
        (Join-Path $env:LOCALAPPDATA 'Programs')
    ) | Where-Object { $_ -and (Test-Path $_) }
    foreach ($r in $roots) {
        $hit = Get-ChildItem -Path $r -Filter $name -Recurse -Depth 3 -File -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

# ------------------------------------------------------------
# Office – az Office Deployment Tool (setup.exe) közvetlenül a Microsofttól,
# így a wingettől független
# ------------------------------------------------------------
function Get-OfficeProductIds {
    param([Parameter(Mandatory)][string]$ConfigXml)
    [xml]$x = Get-Content -Path $ConfigXml -Raw -Encoding UTF8
    return @($x.Configuration.Add.Product | ForEach-Object { $_.ID })
}

function Test-OfficeInstalled {
    param([string[]]$ProductIds)
    $c2r = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if (-not $c2r -or -not $c2r.ProductReleaseIds) { return $false }
    $installed = @($c2r.ProductReleaseIds -split ',' | ForEach-Object { $_.Trim() })
    foreach ($id in $ProductIds) { if ($installed -notcontains $id) { return $false } }
    return $true
}

function Install-Office {
    param(
        [Parameter(Mandatory)][string]$ConfigXml,
        [Parameter(Mandatory)][string]$OdtUrl,
        [Parameter(Mandatory)][string]$DownloadDir
    )
    $ids = Get-OfficeProductIds -ConfigXml $ConfigXml
    if (Test-OfficeInstalled -ProductIds $ids) { return 'SKIP: mar telepitve' }
    $odt = Join-Path $DownloadDir 'office_setup.exe'
    Invoke-SetupDownload -Url $OdtUrl -OutFile $odt | Out-Null
    # Csak érvényes Microsoft-aláírású telepítőt futtatunk
    $sig = Get-AuthenticodeSignature -FilePath $odt
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
        throw "Az Office telepito alairasa nem ervenyes Microsoft-alairas ($($sig.Status))"
    }
    Write-SetupLog "Office telepitese: $($ids -join ', ') - 10-30 perc, a hatterben fut, ablak nem jelenik meg..."
    # Rejtett ablakban: az ODT különben egy üres, fekete konzolablakot nyit, ami fagyásnak tűnik
    $p = Start-SetupProcess -FilePath $odt -ArgumentList @('/configure', "`"$ConfigXml`"") -WorkingDirectory $DownloadDir -WindowStyle Hidden -TimeoutMinutes 120
    if ($p.ExitCode -ne 0 -or -not (Test-OfficeInstalled -ProductIds $ids)) {
        throw ("Office telepites sikertelen (exit {0}). Az Office naplo a %TEMP% mappaban van (<gepnev>-*.log)." -f $p.ExitCode)
    }
}

# ------------------------------------------------------------
# Git: telepítés utáni beállítás és repók klónozása
# ------------------------------------------------------------
# A frissen (wingettel) telepített Git még nincs benne ennek a folyamatnak a PATH-jában
function Get-GitExe {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    foreach ($p in @("$env:ProgramFiles\Git\cmd\git.exe", "${env:ProgramFiles(x86)}\Git\cmd\git.exe", "$env:LOCALAPPDATA\Programs\Git\cmd\git.exe")) {
        if ($p -and (Test-Path $p)) { return $p }
    }
    return $null
}

# A GitHub hivatalos SSH host kulcsai a known_hosts-ba, HTTPS-en (api.github.com/meta) letöltve –
# így az első kapcsolódáskor nem kell "vakon" elfogadni a szerver kulcsát.
function Add-GitHubKnownHosts {
    $sshDir = Join-Path $env:USERPROFILE '.ssh'
    if (-not (Test-Path $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
    $kh = Join-Path $sshDir 'known_hosts'
    $r = Invoke-WebRequest -Uri 'https://api.github.com/meta' -UseBasicParsing -TimeoutSec 30 -UserAgent 'WinSetup'
    $meta = ConvertFrom-Json -InputObject $r.Content
    $keys = @($meta.ssh_keys | Where-Object { $_ })
    if ($keys.Count -eq 0) { throw 'A GitHub nem adott vissza SSH host kulcsot.' }
    $existing = @()
    if (Test-Path $kh) { $existing = @(Get-Content -Path $kh) }
    $add = @($keys | ForEach-Object { "github.com $_" } | Where-Object { $existing -notcontains $_ })
    if ($add.Count -gt 0) { Add-Content -Path $kh -Value $add -Encoding ASCII }
}

# Repók klónozása a megadott mappába. A már létező (nem üres) mappát kihagyja.
# Jelszó/kérdés esetén nem akad meg, hanem hibával leáll (BatchMode, GIT_TERMINAL_PROMPT=0).
# Visszaadja a sikertelen repók nevét.
function Invoke-GitClone {
    param(
        [Parameter(Mandatory)][string]$Git,
        [Parameter(Mandatory)][string[]]$Repos,
        [Parameter(Mandatory)][string]$Directory
    )
    $sshCmd = 'ssh -o BatchMode=yes'
    if (@($Repos | Where-Object { $_ -match '^(git@|ssh://)' }).Count -gt 0) {
        try { Add-GitHubKnownHosts }
        catch {
            Write-SetupLog "A GitHub host kulcsok letoltese sikertelen ($(Get-ShortMessage $_.Exception.Message)); az elso kapcsolodaskor fogadom el." 'WARN'
            $sshCmd = 'ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new'
        }
    }
    $saved = @{ GIT_SSH_COMMAND = $env:GIT_SSH_COMMAND; GIT_TERMINAL_PROMPT = $env:GIT_TERMINAL_PROMPT; GCM_INTERACTIVE = $env:GCM_INTERACTIVE }
    $env:GIT_SSH_COMMAND = $sshCmd
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'never'
    $failed = @()
    try {
        foreach ($url in $Repos) {
            $name = (($url.TrimEnd('/') -split '[/:]')[-1]) -replace '\.git$', ''
            $target = Join-Path $Directory $name
            if ((Test-Path $target) -and @(Get-ChildItem -Path $target -Force -ErrorAction SilentlyContinue).Count -gt 0) {
                Write-SetupLog "Git: '$name' mar letezik ($target), kihagyva"
                continue
            }
            Write-SetupLog "Git clone: $url -> $target"
            $errFile = Join-Path $env:TEMP ("winsetup-git-$name.txt")
            $p = Start-SetupProcess -FilePath $Git -ArgumentList @('clone', '--quiet', $url, "`"$target`"") -NoNewWindow -TimeoutMinutes 30 -RedirectStandardError $errFile
            if ($p.ExitCode -ne 0) {
                $failed += $name
                $why = ''
                if (Test-Path $errFile) {
                    $why = (@(Get-Content -Path $errFile -ErrorAction SilentlyContinue | Where-Object { $_.Trim() }) | Select-Object -Last 3) -join ' | '
                }
                Write-SetupLog "Git clone sikertelen: $url (exit $($p.ExitCode)): $why" 'WARN'
            }
            Remove-Item -LiteralPath $errFile -Force -ErrorAction SilentlyContinue
        }
    } finally {
        foreach ($k in @($saved.Keys)) {
            if ($null -eq $saved[$k]) { Remove-Item -Path "Env:$k" -ErrorAction SilentlyContinue }
            else { Set-Item -Path "Env:$k" -Value $saved[$k] }
        }
    }
    return $failed
}

# ------------------------------------------------------------
# Tailscale: csatlakozás a tailnethez auth key-jel
# ------------------------------------------------------------
function Connect-Tailscale {
    param([Parameter(Mandatory)][string]$AuthKey, [switch]$Unattended, [string]$ExtraArgs)
    $exe = $null
    foreach ($p in @("$env:ProgramFiles\Tailscale\tailscale.exe", "${env:ProgramFiles(x86)}\Tailscale\tailscale.exe")) {
        if ($p -and (Test-Path $p)) { $exe = $p; break }
    }
    if (-not $exe) { $c = Get-Command tailscale.exe -ErrorAction SilentlyContinue | Select-Object -First 1; if ($c) { $exe = $c.Source } }
    if (-not $exe) { throw 'A Tailscale nincs telepitve (a programok kozott be kell pipalni).' }
    # A Tailscale szolgáltatás a telepítés után pár másodperc alatt indul el
    for ($i = 0; $i -lt 30; $i++) {
        $svc = Get-Service -Name 'Tailscale' -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { break }
        if ($svc) { try { Start-Service -Name 'Tailscale' -ErrorAction Stop } catch { } }
        Start-Sleep -Seconds 2
    }
    $tsArgs = @('up', "--authkey=$AuthKey")
    if ($Unattended) { $tsArgs += '--unattended' }
    if ($ExtraArgs) { $tsArgs += @($ExtraArgs -split '\s+' | Where-Object { $_ }) }
    $p = Start-SetupProcess -FilePath $exe -ArgumentList $tsArgs -NoNewWindow -TimeoutMinutes 5
    if ($p.ExitCode -ne 0) { throw "tailscale up sikertelen (exit $($p.ExitCode)). Lejart vagy mar felhasznalt auth key?" }
    Write-SetupLog 'Tailscale: csatlakozva a tailnethez.'
}

# ------------------------------------------------------------
# VS Code bővítmények
# ------------------------------------------------------------
function Get-VsCodeCli {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    $c = Get-Command code.cmd -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in @("$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd", "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd")) {
        if (Test-Path $p) { return $p }
    }
    return $null
}

function Get-VsCodeInstalledExtensions {
    param([Parameter(Mandatory)][string]$Code)
    $ErrorActionPreference = 'Continue'   # a VS Code CLI figyelmeztetései (stderr) ne szakítsák meg
    $out = & $Code --list-extensions 2>$null
    return @($out | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ })
}

# Telepíti a hiányzó bővítményeket; visszaadja azokat, amik utána sem lettek fent
function Install-VsCodeExtensions {
    param([Parameter(Mandatory)][string[]]$Extensions)
    $code = Get-VsCodeCli
    if (-not $code) { throw 'A VS Code nincs telepitve (a programok kozott be kell pipalni).' }
    $installed = @(Get-VsCodeInstalledExtensions -Code $code)
    $todo = @($Extensions | Where-Object { $installed -notcontains $_ })
    if ($todo.Count -eq 0) { Write-SetupLog 'VS Code: minden bovitmeny megvan.'; return @() }
    $cliArgs = @()
    foreach ($e in $todo) { $cliArgs += @('--install-extension', $e) }
    $cliArgs += '--force'
    Write-SetupLog "VS Code: $($todo.Count) bovitmeny telepitese..."
    $ErrorActionPreference = 'Continue'   # a VS Code CLI stderr-je ne szakítsa meg
    # A kimenetet a naplóba írjuk, különben a függvény visszatérési értékébe keveredne
    & $code @cliArgs 2>&1 | ForEach-Object { Write-SetupLog "  VS Code: $_" }
    $installed = @(Get-VsCodeInstalledExtensions -Code $code)
    return @($Extensions | Where-Object { $installed -notcontains $_ })
}

# ------------------------------------------------------------
# Indítópult: programok automatikus indításának engedélyezése / tiltása.
# Ugyanúgy, mint a Feladatkezelő "Indítás" lapja: a StartupApproved kulcsban
# (0x02 = engedélyezve, 0x03 = letiltva). A letiltás előre is beírható: ha a program csak
# később (pl. az első indításakor) veszi fel magát, akkor is letiltva marad.
# Location: 'Run' (mindegyik Run kulcs) | 'HKCU' | 'HKLM' | 'HKLM32' | 'StartupUser' | 'StartupCommon'
# ------------------------------------------------------------
$script:StartupApprovedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'

function Set-StartupApproval {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][bool]$Enabled, [string]$Location = 'Run')
    $targets = switch ($Location) {
        'HKCU'          { @{ Hive = 'HKCU'; Sub = 'Run' } }
        'HKLM'          { @{ Hive = 'HKLM'; Sub = 'Run' } }
        'HKLM32'        { @{ Hive = 'HKLM'; Sub = 'Run32' } }
        'StartupUser'   { @{ Hive = 'HKCU'; Sub = 'StartupFolder' } }
        'StartupCommon' { @{ Hive = 'HKLM'; Sub = 'StartupFolder' } }
        default {
            @{ Hive = 'HKCU'; Sub = 'Run' }
            @{ Hive = 'HKLM'; Sub = 'Run' }
            @{ Hive = 'HKLM'; Sub = 'Run32' }
        }
    }
    $bytes = New-Object byte[] 12
    if ($Enabled) { $bytes[0] = 2 } else { $bytes[0] = 3 }
    foreach ($t in @($targets)) {
        $key = '{0}:\{1}\{2}' -f $t.Hive, $script:StartupApprovedBase, $t.Sub
        if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
        New-ItemProperty -Path $key -Name $Name -PropertyType Binary -Value $bytes -Force | Out-Null
    }
}

# Ha egy engedélyezni kívánt Run bejegyzés hiányzik, létrehozza (ha a program exe-je megvan).
# Ha a program bármelyik Run kulcsba már beírta magát (pl. telepítéskor), nem hoz létre másodikat.
function Add-StartupRunEntry {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Command, [string]$Location = 'HKCU')
    $runKeys = [ordered]@{
        'HKCU'   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
        'HKLM'   = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'
        'HKLM32' = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    }
    foreach ($k in $runKeys.Values) {
        if (Get-ItemProperty -Path $k -Name $Name -ErrorAction SilentlyContinue) { return 'exists' }
    }
    $runKey = if ($runKeys.Contains($Location)) { $runKeys[$Location] } else { $runKeys['HKCU'] }
    $expanded = [Environment]::ExpandEnvironmentVariables($Command)
    $exe = $null
    if ($expanded -match '^\s*"([^"]+)"') { $exe = $Matches[1] }
    elseif ($expanded -match '^\s*(.+?\.exe)(\s|$)') { $exe = $Matches[1] }
    if (-not $exe -or -not (Test-Path -LiteralPath $exe)) { return 'missing-exe' }
    $type = if ($Command -match '%[^%]+%') { 'ExpandString' } else { 'String' }
    if (-not (Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
    New-ItemProperty -Path $runKey -Name $Name -PropertyType $type -Value $Command -Force | Out-Null
    return 'created'
}

# ------------------------------------------------------------
# Tálca: rögzített appok levétele. Nyelvfüggetlen: a „Levétel a tálcáról” menüpont
# szövegét a shell32.dll 5387-es szövegerőforrásából olvassa ki (Windows 7 óta ez az ID).
# ------------------------------------------------------------
function Get-Shell32String {
    param([Parameter(Mandatory)][int]$Id)
    if (-not ('WinSetupShell32' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class WinSetupShell32 {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr LoadLibrary(string lpFileName);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int LoadString(IntPtr hInstance, uint uID, StringBuilder lpBuffer, int nBufferMax);
    public static string Get(uint id) {
        IntPtr h = LoadLibrary("shell32.dll");
        if (h == IntPtr.Zero) return "";
        StringBuilder sb = new StringBuilder(512);
        int n = LoadString(h, id, sb, sb.Capacity);
        return n > 0 ? sb.ToString() : "";
    }
}
'@
    }
    return [WinSetupShell32]::Get([uint32]$Id)
}

# Az "Alkalmazások" (shell:AppsFolder) egy elemének "Levétel a tálcáról" menüpontja, ha van
function Get-TaskbarUnpinVerb {
    param([Parameter(Mandatory)][string]$AppName, [Parameter(Mandatory)][string]$UnpinText)
    $folder = (New-Object -ComObject Shell.Application).NameSpace('shell:::{4234d49b-0245-4df3-b780-3893943456e1}')
    $item = @($folder.Items()) | Where-Object { $_.Name -eq $AppName } | Select-Object -First 1
    if (-not $item) { return $null }
    return (@($item.Verbs()) | Where-Object { ($_.Name -replace '&', '') -eq $UnpinText } | Select-Object -First 1)
}

function Remove-TaskbarPin {
    param([Parameter(Mandatory)][string[]]$AppName)
    # A Win11Debloat a végén újraindítja az Intézőt: megvárjuk, amíg a tálca újra fut
    for ($i = 0; $i -lt 30 -and -not (Get-Process -Name explorer -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Seconds 1 }
    Start-Sleep -Seconds 3
    $unpin = (Get-Shell32String -Id 5387) -replace '&', ''
    if (-not $unpin) { throw 'A "Levetel a talcarol" menupont szovege nem olvashato ki a shell32.dll-bol' }
    $failed = @()
    foreach ($name in $AppName) {
        $verb = Get-TaskbarUnpinVerb -AppName $name -UnpinText $unpin
        if (-not $verb) { Write-SetupLog "Talca: '$name' nincs rogzitve (vagy nincs telepitve)"; continue }
        $verb.DoIt()
        Start-Sleep -Seconds 1
        if (Get-TaskbarUnpinVerb -AppName $name -UnpinText $unpin) { $failed += $name }
        else { Write-SetupLog "Talca: '$name' leveve" }
    }
    if ($failed) { throw "Nem sikerult levenni a talcarol: $($failed -join ', ')" }
}

# ------------------------------------------------------------
# NVIDIA app – a hivatalos oldalról olvassa ki az aktuális x64 linket
# ------------------------------------------------------------
function Resolve-NvidiaAppUrl {
    param([Parameter(Mandatory)][string]$PageUrl)
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'
    try {
        $html = (Invoke-WebRequest -Uri $PageUrl -UseBasicParsing -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' -TimeoutSec 60).Content
    } finally { $ProgressPreference = $old }
    $found = [regex]::Matches($html, 'https://us\.download\.nvidia\.com/nvapp/client/[^"''\s<>]+?\.exe') |
        ForEach-Object { $_.Value } | Where-Object { $_ -notmatch 'arm64' } | Select-Object -Unique
    if (-not $found) { return $null }
    # Ha több verzió is van az oldalon, a legmagasabb verziószámút választjuk
    $best = $found | Sort-Object {
        $m = [regex]::Match($_, 'v(\d+(?:\.\d+)+)')
        if ($m.Success) { [version]$m.Groups[1].Value } else { [version]'0.0' }
    } -Descending | Select-Object -First 1
    return $best
}

function Test-NvidiaGpu {
    return [bool](Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | Where-Object { $_.Name -match 'NVIDIA' })
}

# ------------------------------------------------------------
# Nyomtató: driver csomag (.inf) telepítése + opcionálisan hálózati nyomtató
# ------------------------------------------------------------
function Install-PrinterPackage {
    param(
        [Parameter(Mandatory)][string]$ZipPath,
        [Parameter(Mandatory)][string]$ExtractDir,
        [string]$DriverName,
        [string]$PrinterName,
        [string]$PrinterIp
    )
    if (Test-Path $ExtractDir) { Remove-Item $ExtractDir -Recurse -Force }
    Expand-Archive -Path $ZipPath -DestinationPath $ExtractDir -Force
    $infs = Get-ChildItem -Path $ExtractDir -Recurse -Filter *.inf
    if (-not $infs) { throw "Nincs .inf fajl a csomagban: $ZipPath" }
    foreach ($inf in $infs) {
        $out = & pnputil.exe /add-driver $inf.FullName /install
        Write-SetupLog "pnputil $($inf.Name): exit $LASTEXITCODE"
        if ($LASTEXITCODE -ne 0 -and $LASTEXITCODE -ne 3010) { Write-SetupLog ($out | Out-String) 'WARN' }
    }
    if ($DriverName) {
        if (-not (Get-PrinterDriver -Name $DriverName -ErrorAction SilentlyContinue)) {
            Add-PrinterDriver -Name $DriverName
        }
    }
    if ($PrinterIp) {
        if (-not $DriverName) { throw 'Halozati nyomtatohoz a DriverName is kell.' }
        $port = "IP_$PrinterIp"
        if (-not (Get-PrinterPort -Name $port -ErrorAction SilentlyContinue)) {
            Add-PrinterPort -Name $port -PrinterHostAddress $PrinterIp
        }
        if (-not (Get-Printer -Name $PrinterName -ErrorAction SilentlyContinue)) {
            Add-Printer -Name $PrinterName -DriverName $DriverName -PortName $port
        }
    }
}

# ------------------------------------------------------------
# Kézi telepítőkhöz: megvárja, amíg a megadott nevű folyamatok mind kilépnek
# (sok telepítő elindít egy másik programot, és a saját exe-je hamarabb kilép)
# ------------------------------------------------------------
function Wait-ProcessByName {
    param([string[]]$Name, [int]$TimeoutMinutes = 180)
    if (-not $Name) { return }
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    $quiet = 0
    while ((Get-Date) -lt $deadline) {
        if (@(Get-Process -Name $Name -ErrorAction SilentlyContinue).Count -eq 0) {
            $quiet++
            if ($quiet -ge 3) { return }   # kb. 15 mp-ig nincs ilyen folyamat: kész
        } else {
            $quiet = 0
        }
        Start-Sleep -Seconds 5
    }
    throw ("Nem fejezodott be {0} perc alatt: {1}" -f $TimeoutMinutes, ($Name -join ', '))
}
# ------------------------------------------------------------
# Energiaséma – fix cél-GUID-dal duplikál, így idempotens és nem függ
# a séma (lokalizált) nevétől
# ------------------------------------------------------------
$script:PowerPlans = @{
    'UltimatePerformance' = @{ Source = 'e9a42b02-d5df-448d-aa00-03f14749eb61'; Copy = '6d1b4a7e-2f0c-4c8e-9b5a-57e7a1c0d3f1' }
    'HighPerformance'     = @{ Source = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; Copy = $null }
    'Balanced'            = @{ Source = '381b4222-f694-41f0-9685-ff5bb260df2e'; Copy = $null }
}

function Set-SetupPowerPlan {
    param([Parameter(Mandatory)][string]$Plan)
    if (-not $script:PowerPlans.ContainsKey($Plan)) { throw "Ismeretlen energiaseme: $Plan" }
    $def = $script:PowerPlans[$Plan]
    $guid = $def.Source
    if ($def.Copy) {
        $guid = $def.Copy
        $list = (& powercfg.exe /list) -join "`n"
        if ($list -notmatch [regex]::Escape($guid)) {
            $out = & powercfg.exe /duplicatescheme $def.Source $guid
            if ($LASTEXITCODE -ne 0) { throw "powercfg /duplicatescheme sikertelen: $($out | Out-String)" }
        }
    }
    $out = & powercfg.exe /setactive $guid
    if ($LASTEXITCODE -ne 0) { throw "powercfg /setactive $guid sikertelen: $($out | Out-String)" }
    $active = (& powercfg.exe /getactivescheme) -join ' '
    if ($active -notmatch [regex]::Escape($guid)) { throw "Az aktiv seme nem valtozott: $active" }
}

function Test-HasBattery {
    return [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue)
}

# ------------------------------------------------------------
# Ütemezett feladatok: folytatás bejelentkezéskor, ill. Windows Update körök
# ------------------------------------------------------------
$script:ResumeTaskName = 'WinSetup-Resume'
$script:UpdateTaskName = 'WinSetup-WindowsUpdate'

function Register-ResumeTask {
    param([Parameter(Mandatory)][string]$ScriptPath, [string]$ExtraArgs = '')
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -NoExit -ExecutionPolicy Bypass -File `"$ScriptPath`" $ExtraArgs"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    Register-ScheduledTask -TaskName $script:ResumeTaskName -Action $action -Trigger $trigger -Principal $principal -Force | Out-Null
}

function Unregister-ResumeTask {
    Unregister-ScheduledTask -TaskName $script:ResumeTaskName -Confirm:$false -ErrorAction SilentlyContinue
}

function Register-UpdateTask {
    param([Parameter(Mandatory)][string]$ScriptPath, [string]$ExtraArgs = '')
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$ScriptPath`" -UpdatesOnly $ExtraArgs"
    $trigger = New-ScheduledTaskTrigger -AtStartup
    $trigger.Delay = 'PT2M'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 4)
    Register-ScheduledTask -TaskName $script:UpdateTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

function Unregister-UpdateTask {
    Unregister-ScheduledTask -TaskName $script:UpdateTaskName -Confirm:$false -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------
# Start menü és tálca: rögzített appok.
# A Windows hivatalos útja: a Start menühöz JSON (Configure Start Pins, applyOnce = csak egyszer),
# a tálcához XML (Start Layout policy, PinGeneration = levehető). A Windows a következő
# bejelentkezéskor alkalmazza őket; a tálca zárolását utána egy ütemezett feladat feloldja.
# ------------------------------------------------------------
$script:ExplorerPolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Explorer'
$script:TaskbarUnlockTaskName = 'WinSetup-TaskbarUnlock'

function ConvertTo-StartMenuEnvPath([string]$Path) {
    foreach ($pair in @(@('APPDATA', $env:APPDATA), @('ALLUSERSPROFILE', $env:ALLUSERSPROFILE))) {
        $prefix = [string]$pair[1]
        if ($prefix -and $Path.StartsWith($prefix + '\', [StringComparison]::OrdinalIgnoreCase)) {
            return ('%' + $pair[0] + '%' + $Path.Substring($prefix.Length))
        }
    }
    return $Path
}

# A parancsikon megkeresése a Start menüben: előbb a megadott relatív úton, aztán a neve alapján
# (a név helyettesítő karaktert is tartalmazhat, pl. 'GIMP*').
function Resolve-StartMenuLink([string]$Link) {
    if (-not $Link) { return $null }
    if (-not $Link.EndsWith('.lnk', [StringComparison]::OrdinalIgnoreCase)) { $Link += '.lnk' }
    $roots = @(
        (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
        (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')
    )
    foreach ($r in $roots) {
        $p = Join-Path $r $Link
        if (Test-Path -LiteralPath $p) { return $p }
    }
    $leaf = Split-Path -Path $Link -Leaf
    foreach ($r in $roots) {
        $hit = Get-ChildItem -Path $r -Recurse -File -Filter $leaf -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    # Verziószámos nevek: pl. 'IntelliJ IDEA.lnk' helyett 'IntelliJ IDEA 2026.2.lnk'
    $prefix = [IO.Path]::GetFileNameWithoutExtension($leaf)
    foreach ($r in $roots) {
        $hit = Get-ChildItem -Path $r -Recurse -File -Filter ($prefix + '*.lnk') -ErrorAction SilentlyContinue |
            Sort-Object { $_.BaseName.Length } | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

function Set-RegistryValueSafe([string]$Path, [string]$Name, $Value, [string]$Type) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

# Visszaadja: Start (db), Taskbar (db), Missing (a nem talált parancsikonok neve)
function Set-StartAndTaskbarPins {
    param([Parameter(Mandatory)]$Items, [bool]$TaskbarReplace = $true, [Parameter(Mandatory)][string]$LayoutDir)
    if (-not (Test-Path $LayoutDir)) { New-Item -ItemType Directory -Path $LayoutDir -Force | Out-Null }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    $startPins = New-Object System.Collections.ArrayList
    $taskbarPins = New-Object System.Collections.ArrayList
    $missing = @()
    foreach ($it in @($Items)) {
        $kind = [string]$it.Kind
        $id = [string]$it.AppId
        $idX = [System.Security.SecurityElement]::Escape($id)
        if ($kind -eq 'uwp') {
            $startEntry = [ordered]@{ packagedAppId = $id }
            $tbEntry = "<taskbar:UWA AppUserModelID=`"$idX`" PinGeneration=`"1`"/>"
        } elseif ($kind -eq 'desktopid') {
            $startEntry = [ordered]@{ desktopAppId = $id }
            $tbEntry = "<taskbar:DesktopApp DesktopApplicationID=`"$idX`" PinGeneration=`"1`"/>"
        } else {
            $lnk = Resolve-StartMenuLink ([string]$it.Link)
            if (-not $lnk) { $missing += [string]$it.Name; continue }
            $envPath = ConvertTo-StartMenuEnvPath $lnk
            $startEntry = [ordered]@{ desktopAppLink = $envPath }
            $tbEntry = "<taskbar:DesktopApp DesktopApplicationLinkPath=`"$([System.Security.SecurityElement]::Escape($envPath))`" PinGeneration=`"1`"/>"
        }
        if ($it.Start) { [void]$startPins.Add($startEntry) }
        if ($it.Taskbar) { [void]$taskbarPins.Add($tbEntry) }
    }

    # --- Start menü: JSON, egyszer alkalmazva (utána a felhasználó szabadon módosíthatja) ---
    if ($startPins.Count -gt 0) {
        $json = ConvertTo-Json -InputObject ([ordered]@{ applyOnce = $true; pinnedList = @($startPins) }) -Depth 4 -Compress
        $jsonPath = Join-Path $LayoutDir 'StartPins.json'
        [IO.File]::WriteAllText($jsonPath, $json, $utf8)
        # Csoportházirend formája (24H2 KB5062660-tól): bekapcsolás + a JSON SZÖVEGE
        # (fájl útvonalával a Start menü nem alkalmazta – a 2026-11-29-i tesztben).
        Set-RegistryValueSafe $script:ExplorerPolicyKey 'ConfigureStartPins' 1 'DWord'
        Set-RegistryValueSafe $script:ExplorerPolicyKey 'ConfigureStartPinsJSON' $json 'String'
        # Ugyanez az MDM (Policy CSP) helyén, a JSON szövegével
        $pm = 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start'
        Set-RegistryValueSafe $pm 'ConfigureStartPins' $json 'String'
        Set-RegistryValueSafe $pm 'ConfigureStartPins_ProviderSet' 1 'DWord'
    }

    # --- Tálca: XML a Start Layout policy-vel; a zárolást az első bejelentkezés után feloldjuk ---
    if ($taskbarPins.Count -gt 0) {
        $placement = if ($TaskbarReplace) { ' PinListPlacement="Replace"' } else { '' }
        $pinLines = ($taskbarPins | ForEach-Object { '        ' + $_ }) -join "`r`n"
        $xml = '<?xml version="1.0" encoding="utf-8"?>' + "`r`n" +
            '<LayoutModificationTemplate xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"' +
            ' xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"' +
            ' xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"' +
            ' xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout" Version="1">' + "`r`n" +
            "  <CustomTaskbarLayoutCollection$placement>`r`n" +
            "    <defaultlayout:TaskbarLayout>`r`n" +
            "      <taskbar:TaskbarPinList>`r`n" +
            $pinLines + "`r`n" +
            "      </taskbar:TaskbarPinList>`r`n" +
            "    </defaultlayout:TaskbarLayout>`r`n" +
            "  </CustomTaskbarLayoutCollection>`r`n" +
            '</LayoutModificationTemplate>' + "`r`n"
        [void][xml]$xml   # érvényes XML-e
        $xmlPath = Join-Path $LayoutDir 'TaskbarLayout.xml'
        [IO.File]::WriteAllText($xmlPath, $xml, $utf8)
        Set-RegistryValueSafe $script:ExplorerPolicyKey 'StartLayoutFile' $xmlPath 'ExpandString'
        Set-RegistryValueSafe $script:ExplorerPolicyKey 'LockedStartLayout' 1 'DWord'
        Register-TaskbarUnlockTask
    }
    return [pscustomobject]@{ Start = $startPins.Count; Taskbar = $taskbarPins.Count; Missing = $missing }
}

# Bejelentkezés után 3 perccel feloldja a tálca zárolását (a rögzített ikonok maradnak), majd törli magát
function Register-TaskbarUnlockTask {
    $cmd = "Set-ItemProperty -Path '$($script:ExplorerPolicyKey)' -Name 'LockedStartLayout' -Value 0 -Type DWord; " +
           "Unregister-ScheduledTask -TaskName '$($script:TaskbarUnlockTaskName)' -Confirm:`$false"
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -Command `"$cmd`""
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $trigger.Delay = 'PT3M'
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName $script:TaskbarUnlockTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

# ------------------------------------------------------------
# Laptop: kijelző frissítési frekvenciája az áramforrás szerint (töltőről / akkuról).
# A lib\Set-RefreshRate.ps1 a ProgramData-ba kerül, és egy ütemezett feladat futtatja a
# bejelentkezett felhasználó nevében: bejelentkezéskor, töltő be-/kihúzásakor és ébredéskor.
# ------------------------------------------------------------
$script:RefreshRateTaskName = 'WinSetup-RefreshRate'

function Register-RefreshRateTask {
    param([Parameter(Mandatory)][int]$AcHz, [Parameter(Mandatory)][int]$DcHz)
    $dir = Join-Path $env:ProgramData 'WinSetup\RefreshRate'
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $src = Join-Path $PSScriptRoot 'Set-RefreshRate.ps1'
    if (-not (Test-Path $src)) { throw "Nincs meg: $src" }
    $scriptPath = Join-Path $dir 'Set-RefreshRate.ps1'
    Copy-Item -LiteralPath $src -Destination $scriptPath -Force
    (Get-Item -LiteralPath $scriptPath).IsReadOnly = $false

    # conhost --headless: ablak nélkül fut (nem villan fel konzol)
    $taskArgs = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`" -AcHz $AcHz -DcHz $DcHz"
    $kernelPower = "*[System[Provider[@Name='Microsoft-Windows-Kernel-Power'] and (EventID=105 or EventID=507)]]"
    $resume = "*[System[Provider[@Name='Microsoft-Windows-Power-Troubleshooter'] and EventID=1]]"
    $sub = {
        param([string]$Filter)
        [System.Security.SecurityElement]::Escape("<QueryList><Query Id=`"0`" Path=`"System`"><Select Path=`"System`">$Filter</Select></Query></QueryList>")
    }
    $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>WinSetup: a kijelzo frissitesi frekvenciaja az aramforras szerint (toltorol $AcHz Hz, akkurol $DcHz Hz).</Description>
  </RegistrationInfo>
  <Triggers>
    <LogonTrigger><Enabled>true</Enabled></LogonTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>$(& $sub $kernelPower)</Subscription></EventTrigger>
    <EventTrigger><Enabled>true</Enabled><Subscription>$(& $sub $resume)</Subscription></EventTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <GroupId>S-1-5-32-545</GroupId>
      <RunLevel>LeastPrivilege</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>Queue</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>false</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings><StopOnIdleEnd>false</StopOnIdleEnd><RestartOnIdle>false</RestartOnIdle></IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT2M</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>conhost.exe</Command>
      <Arguments>$([System.Security.SecurityElement]::Escape($taskArgs))</Arguments>
    </Exec>
  </Actions>
</Task>
"@
    [void][xml]$xml   # érvényes XML-e
    Register-ScheduledTask -TaskName $script:RefreshRateTaskName -Xml $xml -Force | Out-Null
    # Most rögtön is lefut (a bejelentkezett felhasználó nevében)
    try { Start-ScheduledTask -TaskName $script:RefreshRateTaskName } catch { }
}

Export-ModuleMember -Function *
