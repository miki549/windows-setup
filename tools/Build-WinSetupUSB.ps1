<#
.SYNOPSIS
    WinSetup – grafikus konfigurátor: kipipálod, mi legyen a gépen, és elkészíti vagy frissíti
    a személyre szabott Windows 11 telepítő pendrive-ot.

.DESCRIPTION
    Két művelet (az ablak alján két gomb):
      - "Teljes pendrive (Windows + beállítások)": LETÖRLI a pendrive-ot, ráteszi a Windowst a
        Windows ISO-ból és a személyre szabást. Lassú (a pendrive-tól függően 10-50 perc).
      - "Csak beállítások frissítése": egy már elkészített Windows telepítő pendrive-on csak a
        személyre szabást (autounattend.xml + windows-setup mappa) cseréli. Nem formáz, a
        Windowshoz nem nyúl, pár másodperc.

    Programok fül: "A gépen lévő programok beolvasása" összegyűjti (winget), mi van telepítve
    ezen a gépen. A listában ✓ jelöli őket; a katalógusban nem szereplők alul, egy külön
    csoportban jelennek meg, onnan is kipipálhatod őket.

    További fülek: Windows beállítások (Win11Debloat: beállítások és eltávolítandó appok, magyar
    magyarázattal), Indítópult (mi induljon a géppel), VS Code bővítmények, Rendszer (gépnév,
    energiaséma, Windows Update), Hálózat (Wi-Fi, Tailscale), Git és GitHub, Saját scriptek.

    A beállításaidat megjegyzi (bezáráskor és a pendrive készítésekor): %APPDATA%\WinSetup\gui-state.json.
    A jelszavakat és kulcsokat csak titkosítva (DPAPI, a te Windows-fiókodhoz kötve), és csak ha
    a "Fiók és ISO" fülön ezt bekapcsolva hagyod.
    Az "Alapértékek" gomb visszaállítja az alapállapotot (a repó config mappája szerint).
    Az ablak leírása: tools\gui\MainWindow.xaml.

    Rendszergazdaként futtasd:
        powershell -ExecutionPolicy Bypass -File .\tools\Build-WinSetupUSB.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$catalogPath = Join-Path $RepoRoot 'config\catalog.psd1'
if (-not (Test-Path $catalogPath)) { throw "Nincs meg a katalogus: $catalogPath" }
$catalog = Import-PowerShellDataFile -Path $catalogPath
$script:BaseCfg = Import-PowerShellDataFile -Path (Join-Path $RepoRoot 'config\setup.psd1')   # alapértékek
$statePath = Join-Path $env:APPDATA 'WinSetup\gui-state.json'
$FoundCategory = 'Egyéb programok (ezen a gépen találtam, nincs a katalógusban)'
$script:Mark = '✓ '

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# Az ablak leírása: tools\gui\MainWindow.xaml
$xamlPath = Join-Path $PSScriptRoot 'gui\MainWindow.xaml'
if (-not (Test-Path $xamlPath)) { throw "Nincs meg az ablak leirasa: $xamlPath" }
$xaml = New-Object System.Xml.XmlDocument
$xaml.Load($xamlPath)

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)
function Ctl([string]$n) { return $win.FindName($n) }
function New-Th([double]$L, [double]$T, [double]$R, [double]$B) { return New-Object System.Windows.Thickness -ArgumentList $L, $T, $R, $B }
function Show-Msg([string]$Text, [string]$Title) { [void][System.Windows.MessageBox]::Show($Text, $Title) }
function Test-StateProp($State, [string]$Name) { return ($null -ne $State -and $null -ne $State.PSObject.Properties[$Name]) }

function New-Text([string]$Text, [string]$Color = '', [switch]$Bold, [double]$Size = 0) {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text
    $t.TextWrapping = [System.Windows.TextWrapping]::Wrap
    if ($Color) { $t.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Color) }
    if ($Bold) { $t.FontWeight = [System.Windows.FontWeights]::Bold }
    if ($Size -gt 0) { $t.FontSize = $Size }
    return $t
}
function New-HPanel {
    $p = New-Object System.Windows.Controls.StackPanel
    $p.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    return $p
}
function Get-ComboTag($Combo) {
    $it = $Combo.SelectedItem
    if ($it) { return [string]$it.Tag }
    return ''
}
function Set-ComboTag($Combo, [string]$Tag) {
    for ($i = 0; $i -lt $Combo.Items.Count; $i++) {
        if ([string]$Combo.Items[$i].Tag -eq $Tag) { $Combo.SelectedIndex = $i; return }
    }
    $Combo.SelectedIndex = 0
}
function Get-IntField([string]$Name) {
    $v = 0
    if ([int]::TryParse((Ctl $Name).Text.Trim(), [ref]$v)) { return $v }
    return -1
}

# Jelszavak, kulcsok az állapotfájlban: DPAPI (csak ez a Windows-fiók, ezen a gépen tudja visszafejteni)
function Protect-Secret([string]$Text) {
    if (-not $Text) { return '' }
    $ss = New-Object System.Security.SecureString
    foreach ($ch in $Text.ToCharArray()) { $ss.AppendChar($ch) }
    $ss.MakeReadOnly()
    return (ConvertFrom-SecureString -SecureString $ss)
}
function Unprotect-Secret([string]$Blob) {
    if (-not $Blob) { return '' }
    try {
        $ss = ConvertTo-SecureString -String $Blob
        $ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($ss)
        try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr) } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
    } catch { return '' }
}

# ============================================================
# Programok (kategóriánként)
# ============================================================
$script:AppChecks = New-Object System.Collections.ArrayList
$script:AppById = @{}          # winget ID -> CheckBox (kis-/nagybetű nem számít)
$script:CatalogNames = @{}     # a katalógus ID-i -> név
$script:CategoryPanels = @{}
$script:CategoryHeaders = @{}
$appsPanel = Ctl 'AppsPanel'

function Get-AppCategoryPanel {
    param([Parameter(Mandatory)][string]$Title, [switch]$WithSelectButtons)
    if ($script:CategoryPanels.ContainsKey($Title)) { return $script:CategoryPanels[$Title] }
    $hdrRow = New-Object System.Windows.Controls.StackPanel
    $hdrRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal
    $hdrRow.Margin = New-Th 0 8 0 2
    $hdr = New-Object System.Windows.Controls.TextBlock
    $hdr.Text = $Title
    $hdr.FontWeight = [System.Windows.FontWeights]::Bold
    $hdr.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    [void]$hdrRow.Children.Add($hdr)
    if ($WithSelectButtons) {
        foreach ($b in @(@{ Text = 'Mind'; Value = $true }, @{ Text = 'Egyik sem'; Value = $false })) {
            $btn = New-Object System.Windows.Controls.Button
            $btn.Content = $b.Text
            $btn.Margin = New-Th 10 0 0 0
            $btn.Padding = New-Th 6 0 6 0
            $btn.Tag = @{ Title = $Title; Value = $b.Value }
            $btn.Add_Click({
                param($s, $e)
                $panel = $script:CategoryPanels[$s.Tag.Title]
                if ($panel) { foreach ($c in $panel.Children) { $c.IsChecked = [bool]$s.Tag.Value } }
            })
            [void]$hdrRow.Children.Add($btn)
        }
    }
    $wrap = New-Object System.Windows.Controls.WrapPanel
    [void]$appsPanel.Children.Add($hdrRow)
    [void]$appsPanel.Children.Add($wrap)
    $script:CategoryPanels[$Title] = $wrap
    $script:CategoryHeaders[$Title] = $hdrRow
    return $wrap
}

function Add-AppCheckBox {
    param($Panel, [string]$Name, [string]$Id, [bool]$Checked)
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $Name
    $cb.Tag = $Id
    $cb.IsChecked = $Checked
    $cb.ToolTip = $Id
    $cb.Width = 235
    $cb.Margin = New-Th 2 3 2 3
    [void]$Panel.Children.Add($cb)
    [void]$script:AppChecks.Add($cb)
    $script:AppById[$Id] = $cb
}

function Add-FoundApp([string]$Id, [string]$Name, [bool]$Checked) {
    $panel = Get-AppCategoryPanel -Title $FoundCategory -WithSelectButtons
    Add-AppCheckBox -Panel $panel -Name $Name -Id $Id -Checked $Checked
}

function Remove-FoundGroup {
    if (-not $script:CategoryPanels.ContainsKey($FoundCategory)) { return }
    $wrap = $script:CategoryPanels[$FoundCategory]
    foreach ($cb in @($wrap.Children)) {
        $script:AppById.Remove([string]$cb.Tag)
        [void]$script:AppChecks.Remove($cb)
    }
    $appsPanel.Children.Remove($script:CategoryHeaders[$FoundCategory])
    $appsPanel.Children.Remove($wrap)
    $script:CategoryPanels.Remove($FoundCategory)
    $script:CategoryHeaders.Remove($FoundCategory)
}

foreach ($cat in @($catalog.Apps | ForEach-Object { $_.Category } | Select-Object -Unique)) {
    $panel = Get-AppCategoryPanel -Title $cat
    foreach ($app in @($catalog.Apps | Where-Object { $_.Category -eq $cat })) {
        Add-AppCheckBox -Panel $panel -Name $app.Name -Id $app.Id -Checked ([bool]$app.Default)
        $script:CatalogNames[$app.Id] = $app.Name
    }
}

# ============================================================
# Office
# ============================================================
$script:ProdIds = @($catalog.OfficeProducts | ForEach-Object { [string]$_.Id })
foreach ($pr in $catalog.OfficeProducts) { [void](Ctl 'OfficeProduct').Items.Add($pr.Name) }
$script:LangChecks = New-Object System.Collections.ArrayList
$script:LangDefaults = @{}
foreach ($lng in $catalog.OfficeLanguages) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $lng.Name; $cb.Tag = $lng.Id; $cb.Margin = New-Th 0 0 14 0
    [void](Ctl 'OfficeLangs').Children.Add($cb)
    [void]$script:LangChecks.Add($cb)
    $script:LangDefaults[$lng.Id] = [bool]$lng.Default
}
$script:OfficeAppChecks = New-Object System.Collections.ArrayList
$script:OfficeAppDefaults = @{}
foreach ($oa in $catalog.OfficeApps) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $oa.Name; $cb.Tag = $oa.Id; $cb.Width = 120; $cb.Margin = New-Th 2 3 2 3
    [void](Ctl 'OfficeApps').Children.Add($cb)
    [void]$script:OfficeAppChecks.Add($cb)
    $script:OfficeAppDefaults[$oa.Id] = [bool]$oa.Default
}

# ============================================================
# Windows beállítások és eltávolítandó appok (Win11Debloat)
# A lista: config\debloat-catalog.json (a rögzített Win11Debloat verzióból, magyar feliratokkal).
# Alapértékek: config\debloat.json. Ha a lista hiányzik, a repó debloat.json-ja kerül a pendrive-ra.
# ============================================================
$script:DebloatCatalog = $null
$script:DebloatDefaults = $null
$script:FeatureChecks = @{}       # FeatureId -> CheckBox
$script:GroupCombos = @{}         # GroupId -> ComboBox (Tag: a választható értékek)
$script:DebloatAppChecks = New-Object System.Collections.ArrayList
try {
    $dcPath = Join-Path $RepoRoot 'config\debloat-catalog.json'
    if (Test-Path $dcPath) { $script:DebloatCatalog = [IO.File]::ReadAllText($dcPath, [Text.Encoding]::UTF8) | ConvertFrom-Json }
    $djPath = Join-Path $RepoRoot 'config\debloat.json'
    if (Test-Path $djPath) {
        $dj = [IO.File]::ReadAllText($djPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $script:DebloatDefaults = [pscustomobject]@{
            Tweaks = @(@($dj.Tweaks) | Where-Object { $_ -and $_.Value } | ForEach-Object { [string]$_.Name })
            Apps   = @(@($dj.Apps) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        }
    }
} catch {
    $script:DebloatCatalog = $null
}

function Update-DebloatAppCount {
    $n = @($script:DebloatAppChecks | Where-Object { $_.IsChecked }).Count
    (Ctl 'DebloatAppCount').Text = "$n app lesz eltávolítva"
}

if ($script:DebloatCatalog) {
    $tp = Ctl 'TweaksPanel'
    foreach ($cat in @($script:DebloatCatalog.Categories)) {
        $groups = @($script:DebloatCatalog.Groups | Where-Object { $_.Category -eq $cat.Id })
        $feats = @($script:DebloatCatalog.Features | Where-Object { $_.Category -eq $cat.Id })
        if (($groups.Count + $feats.Count) -eq 0) { continue }
        $h = New-Text ([string]$cat.Name) -Bold -Size 14
        $h.Margin = New-Th 0 14 0 4
        [void]$tp.Children.Add($h)
        foreach ($g in $groups) {
            $row = New-HPanel
            $row.Margin = New-Th 0 3 0 3
            $lbl = New-Text ([string]$g.Label + ':')
            $lbl.Width = 340
            $lbl.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $lbl.ToolTip = [string]$g.Original
            $combo = New-Object System.Windows.Controls.ComboBox
            $combo.Width = 330
            [void]$combo.Items.Add('(nem változtat)')
            foreach ($v in @($g.Values)) { [void]$combo.Items.Add([string]$v.Label) }
            $combo.Tag = @($g.Values)
            $combo.SelectedIndex = 0
            [void]$row.Children.Add($lbl)
            [void]$row.Children.Add($combo)
            [void]$tp.Children.Add($row)
            $script:GroupCombos[[string]$g.Id] = $combo
        }
        foreach ($f in $feats) {
            $chk = New-Object System.Windows.Controls.CheckBox
            $sp = New-Object System.Windows.Controls.StackPanel
            [void]$sp.Children.Add((New-Text ([string]$f.Label)))
            $help = New-Text ([string]$f.Help) '#777777' -Size 11
            $help.MaxWidth = 700
            [void]$sp.Children.Add($help)
            $chk.Content = $sp
            $chk.ToolTip = [string]$f.Original
            $chk.Tag = [string]$f.Id
            $chk.Margin = New-Th 0 4 0 4
            [void]$tp.Children.Add($chk)
            $script:FeatureChecks[[string]$f.Id] = $chk
        }
    }

    $ap = Ctl 'DebloatAppsPanel'
    foreach ($grp in @($script:DebloatCatalog.AppGroups)) {
        $items = @($script:DebloatCatalog.Apps | Where-Object { $_.Recommendation -eq $grp.Id })
        if ($items.Count -eq 0) { continue }
        $hdrRow = New-HPanel
        $hdrRow.Margin = New-Th 0 10 0 2
        $hdrColor = if ($grp.Id -eq 'unsafe') { '#B00020' } else { '' }
        $hdr = New-Text ([string]$grp.Name) $hdrColor -Bold
        $hdr.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [void]$hdrRow.Children.Add($hdr)
        $wrap = New-Object System.Windows.Controls.WrapPanel
        foreach ($b in @(@{ Text = 'Mind'; Value = $true }, @{ Text = 'Egyik sem'; Value = $false })) {
            $btn = New-Object System.Windows.Controls.Button
            $btn.Content = $b.Text
            $btn.Margin = New-Th 10 0 0 0
            $btn.Padding = New-Th 6 0 6 0
            $btn.Tag = @{ Panel = $wrap; Value = $b.Value }
            $btn.Add_Click({
                param($s, $e)
                foreach ($c in $s.Tag.Panel.Children) {
                    if ($c.Visibility -eq [System.Windows.Visibility]::Visible) { $c.IsChecked = [bool]$s.Tag.Value }
                }
                Update-DebloatAppCount
            })
            [void]$hdrRow.Children.Add($btn)
        }
        [void]$ap.Children.Add($hdrRow)
        [void]$ap.Children.Add($wrap)
        foreach ($a in $items) {
            $c = New-Object System.Windows.Controls.CheckBox
            $c.Content = [string]$a.Name
            $c.Tag = [string[]]@($a.Ids)
            $c.ToolTip = ("{0}`n{1}" -f [string]$a.Description, (@($a.Ids) -join ', '))
            $c.Width = 250
            $c.Margin = New-Th 2 3 2 3
            $c.Add_Click({ Update-DebloatAppCount })
            [void]$wrap.Children.Add($c)
            [void]$script:DebloatAppChecks.Add($c)
        }
    }
    (Ctl 'DebloatAppFilter').Add_TextChanged({
        $q = (Ctl 'DebloatAppFilter').Text.Trim()
        foreach ($c in $script:DebloatAppChecks) {
            $hit = (-not $q) -or ([string]$c.Content).IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                   ((@($c.Tag) -join ' ').IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0)
            $c.Visibility = if ($hit) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Collapsed }
        }
    })
} else {
    (Ctl 'DebloatInfo').Text = 'Nincs meg a config\debloat-catalog.json, ezért itt nem állítható semmi: a repó config\debloat.json beállításai kerülnek a pendrive-ra.'
    (Ctl 'DebloatInfo').Foreground = [System.Windows.Media.Brushes]::DarkOrange
}

# A Debloat rész beállítása a megadott Tweaks / Apps listák szerint
function Set-DebloatUi($Db) {
    $tw = @(); $da = @()
    if ($Db) {
        $tw = @(@($Db.Tweaks) | Where-Object { $_ } | ForEach-Object { [string]$_ })
        $da = @(@($Db.Apps) | Where-Object { $_ } | ForEach-Object { [string]$_ })
    }
    foreach ($k in @($script:FeatureChecks.Keys)) { $script:FeatureChecks[$k].IsChecked = ($tw -contains $k) }
    foreach ($k in @($script:GroupCombos.Keys)) {
        $combo = $script:GroupCombos[$k]
        $vals = @($combo.Tag)
        $idx = 0
        for ($i = 0; $i -lt $vals.Count; $i++) {
            $fids = @($vals[$i].FeatureIds)
            if ($fids.Count -gt 0 -and @($fids | Where-Object { $tw -notcontains $_ }).Count -eq 0) { $idx = $i + 1; break }
        }
        $combo.SelectedIndex = $idx
    }
    foreach ($c in $script:DebloatAppChecks) { $c.IsChecked = (@(@($c.Tag) | Where-Object { $da -contains $_ }).Count -gt 0) }
    if ($script:DebloatCatalog) {
        (Ctl 'DebloatAppFilter').Text = ''
        Update-DebloatAppCount
    }
}

function Get-DebloatSelection {
    if (-not $script:DebloatCatalog) { return $null }
    $tw = New-Object System.Collections.ArrayList
    foreach ($f in @($script:DebloatCatalog.Features)) {
        $chk = $script:FeatureChecks[[string]$f.Id]
        if ($chk -and $chk.IsChecked) { [void]$tw.Add([string]$f.Id) }
    }
    foreach ($g in @($script:DebloatCatalog.Groups)) {
        $combo = $script:GroupCombos[[string]$g.Id]
        if ($combo -and $combo.SelectedIndex -gt 0) {
            foreach ($fid in @(@($combo.Tag)[$combo.SelectedIndex - 1].FeatureIds)) { [void]$tw.Add([string]$fid) }
        }
    }
    $da = @(foreach ($c in $script:DebloatAppChecks) { if ($c.IsChecked) { @($c.Tag) } })
    return [ordered]@{ Tweaks = @($tw); Apps = @($da | ForEach-Object { [string]$_ }) }
}

# ============================================================
# Start menü és tálca: rögzített appok
# ============================================================
$script:PinChoices = @{}   # a hozzáadó lista szövege -> elem
$script:StartMenuRoots = @(
    (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs'),
    (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs')
)

# Ennek a gépnek a Start menü parancsikonjai (az eltávolítók és súgók nélkül)
function Get-StartMenuShortcuts {
    $skip = '(?i)uninstall|eltávolít|readme|release notes|documentation|website|\bhelp\b|súgó|manual'
    foreach ($root in $script:StartMenuRoots) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter '*.lnk' -ErrorAction SilentlyContinue)) {
            if ($f.BaseName -match $skip) { continue }
            [pscustomobject]@{ Name = $f.BaseName; Link = $f.FullName.Substring($root.Length + 1); Full = $f.FullName }
        }
    }
}

function Get-PinKey($Data) {
    if ([string]$Data.Kind -eq 'lnk') { return 'lnk:' + ([string]$Data.Link).ToLowerInvariant() }
    return ([string]$Data.Kind) + ':' + ([string]$Data.AppId).ToLowerInvariant()
}

function Get-BuiltinPin([string]$AppId) {
    foreach ($b in @($catalog.PinBuiltins)) {
        if ([string]$b.AppId -ieq $AppId) { return [pscustomobject]@{ Name = [string]$b.Name; Kind = [string]$b.Kind; Link = ''; AppId = [string]$b.AppId } }
    }
    return $null
}

function Add-PinItem($Data, [bool]$Start, [bool]$Taskbar) {
    $list = Ctl 'PinList'
    $key = Get-PinKey $Data
    foreach ($r in $list.Items) {
        if ($r.Tag.Key -eq $key) {
            if ($Start) { $r.Tag.Start.IsChecked = $true }
            if ($Taskbar) { $r.Tag.Taskbar.IsChecked = $true }
            return $false
        }
    }
    $row = New-HPanel
    $row.Margin = New-Th 0 2 0 2
    $cs = New-Object System.Windows.Controls.CheckBox
    $cs.Content = 'Start'; $cs.IsChecked = $Start; $cs.Width = 64
    $cs.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $ct = New-Object System.Windows.Controls.CheckBox
    $ct.Content = 'Tálca'; $ct.IsChecked = $Taskbar; $ct.Width = 64
    $ct.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text ([string]$Data.Name)))
    $detail = switch ([string]$Data.Kind) { 'uwp' { 'Windows app' } 'desktopid' { 'Windows' } default { [string]$Data.Link } }
    [void]$sp.Children.Add((New-Text $detail '#777777' -Size 11))
    [void]$row.Children.Add($cs)
    [void]$row.Children.Add($ct)
    [void]$row.Children.Add($sp)
    $row.Tag = @{ Key = $key; Data = $Data; Start = $cs; Taskbar = $ct }
    [void]$list.Items.Add($row)
    return $true
}

# A hozzáadó lista: a Windows appjai + ennek a gépnek a Start menü parancsikonjai
function Update-PinChoices {
    $combo = Ctl 'PinAdd'
    $combo.Items.Clear()
    $script:PinChoices = @{}
    foreach ($b in @($catalog.PinBuiltins)) {
        $text = "$($b.Name)  (Windows)"
        $script:PinChoices[$text] = [pscustomobject]@{ Name = [string]$b.Name; Kind = [string]$b.Kind; Link = ''; AppId = [string]$b.AppId }
        [void]$combo.Items.Add($text)
    }
    $seen = @{}
    foreach ($s in @(Get-StartMenuShortcuts | Sort-Object Name)) {
        $text = [string]$s.Name
        if ($seen.ContainsKey($text)) { $text = "$($s.Name)  ($($s.Link))" }
        $seen[[string]$s.Name] = $true
        if ($script:PinChoices.ContainsKey($text)) { continue }
        $script:PinChoices[$text] = [pscustomobject]@{ Name = [string]$s.Name; Kind = 'lnk'; Link = [string]$s.Link; AppId = '' }
        [void]$combo.Items.Add($text)
    }
}

# Ennek a gépnek a mostani Start menü és tálca rögzítései
function Import-CurrentPins {
    $shortcuts = @(Get-StartMenuShortcuts)
    $byName = @{}; $byFull = @{}
    foreach ($s in $shortcuts) {
        if (-not $byName.ContainsKey([string]$s.Name)) { $byName[[string]$s.Name] = $s }
        $byFull[[string]$s.Full] = $s
    }
    $nStart = 0; $nTb = 0; $note = ''
    # 1) Start menü: Export-StartLayout (JSON)
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-start-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        Export-StartLayout -Path $tmp -ErrorAction Stop
        $j = [IO.File]::ReadAllText($tmp, [Text.Encoding]::UTF8) | ConvertFrom-Json
        $appNames = @{}
        try { foreach ($a in @(Get-StartApps)) { $appNames[[string]$a.AppID] = [string]$a.Name } } catch { }
        foreach ($p in @($j.pinnedList)) {
            $d = $null
            if ($p.desktopAppLink) {
                $full = [Environment]::ExpandEnvironmentVariables([string]$p.desktopAppLink)
                $s = $byFull[$full]
                if ($s) { $d = [pscustomobject]@{ Name = [string]$s.Name; Kind = 'lnk'; Link = [string]$s.Link; AppId = '' } }
                else {
                    $leaf = [IO.Path]::GetFileNameWithoutExtension($full)
                    $d = [pscustomobject]@{ Name = $leaf; Kind = 'lnk'; Link = "$leaf.lnk"; AppId = '' }
                }
            } elseif ($p.packagedAppId -or $p.desktopAppId) {
                $kind = if ($p.packagedAppId) { 'uwp' } else { 'desktopid' }
                $id = if ($p.packagedAppId) { [string]$p.packagedAppId } else { [string]$p.desktopAppId }
                $d = Get-BuiltinPin $id
                if (-not $d) {
                    $n = $appNames[$id]
                    if (-not $n) { $n = ($id -split '[_!]')[0] }
                    $d = [pscustomobject]@{ Name = $n; Kind = $kind; Link = ''; AppId = $id }
                }
            }
            if ($d) { [void](Add-PinItem -Data $d -Start $true -Taskbar $false); $nStart++ }
        }
    } catch {
        $note = " A Start menüt nem tudtam kiolvasni ($($_.Exception.Message))."
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
    # 2) Tálca: a rögzített parancsikonok mappája
    $tbDir = Join-Path $env:APPDATA 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
    $shell = New-Object -ComObject WScript.Shell
    foreach ($f in @(Get-ChildItem -LiteralPath $tbDir -Filter '*.lnk' -File -ErrorAction SilentlyContinue)) {
        $target = ''
        try { $target = [string]$shell.CreateShortcut($f.FullName).TargetPath } catch { }
        $d = $null
        if ($target -match '\\explorer\.exe$' -or $f.BaseName -in @('File Explorer', 'Fájlkezelő')) {
            $d = Get-BuiltinPin 'Microsoft.Windows.Explorer'
        } elseif ($byName.ContainsKey($f.BaseName)) {
            $s = $byName[$f.BaseName]
            $d = [pscustomobject]@{ Name = [string]$s.Name; Kind = 'lnk'; Link = [string]$s.Link; AppId = '' }
        } else {
            $s = $null
            if ($target) {
                foreach ($c in $shortcuts) {
                    try { if ([string]$shell.CreateShortcut($c.Full).TargetPath -ieq $target) { $s = $c; break } } catch { }
                }
            }
            if ($s) { $d = [pscustomobject]@{ Name = [string]$s.Name; Kind = 'lnk'; Link = [string]$s.Link; AppId = '' } }
            else { $d = [pscustomobject]@{ Name = $f.BaseName; Kind = 'lnk'; Link = "$($f.BaseName).lnk"; AppId = '' } }
        }
        if ($d) { [void](Add-PinItem -Data $d -Start $false -Taskbar $true); $nTb++ }
    }
    (Ctl 'PinStatus').Text = "Átvéve: $nStart Start menü és $nTb tálca elem. A tálcára tett Windows-appokat (pl. Számológép) innen nem látom, azokat alul add hozzá.$note"
}

(Ctl 'PinScan').Add_Click({
    try {
        $win.Cursor = [System.Windows.Input.Cursors]::Wait
        Import-CurrentPins
    } catch {
        (Ctl 'PinStatus').Text = "Hiba az átvételnél: $($_.Exception.Message)"
    } finally {
        $win.Cursor = $null
    }
})
function Add-PinFromCombo {
    $combo = Ctl 'PinAdd'
    $t = ([string]$combo.Text).Trim()
    if (-not $t) { return }
    $d = $script:PinChoices[$t]
    if (-not $d) {
        $n = $t -replace '(?i)\.lnk$', ''
        $d = [pscustomobject]@{ Name = $n; Kind = 'lnk'; Link = "$n.lnk"; AppId = '' }
    }
    if (-not (Add-PinItem -Data $d -Start $true -Taskbar $true)) { (Ctl 'PinStatus').Text = "Már a listában van: $($d.Name)" }
    $combo.Text = ''
}
(Ctl 'PinAddBtn').Add_Click({ try { Add-PinFromCombo } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' } })
(Ctl 'PinAdd').Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { try { Add-PinFromCombo } catch { } }
})
(Ctl 'PinRemove').Add_Click({
    $lb = Ctl 'PinList'
    if ($lb.SelectedIndex -ge 0) { $lb.Items.RemoveAt($lb.SelectedIndex) }
})
function Move-PinItem([int]$Delta) {
    $lb = Ctl 'PinList'
    $i = $lb.SelectedIndex
    if ($i -lt 0) { return }
    $j = $i + $Delta
    if ($j -lt 0 -or $j -ge $lb.Items.Count) { return }
    $item = $lb.Items[$i]
    $lb.Items.RemoveAt($i)
    $lb.Items.Insert($j, $item)
    $lb.SelectedIndex = $j
}
(Ctl 'PinUp').Add_Click({ Move-PinItem -1 })
(Ctl 'PinDown').Add_Click({ Move-PinItem 1 })

# ============================================================
# Indítópult (mi induljon a géppel)
# ============================================================
$script:ApprovedBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
$script:StartupLocNames = @{
    Run = 'Run'; HKCU = 'felhasználói Run'; HKLM = 'gépszintű Run'; HKLM32 = 'gépszintű Run (32 bites)'
    StartupUser = 'Indítópult mappa'; StartupCommon = 'közös Indítópult mappa'
}

# A Feladatkezelő "Indítás" lapjának állapota (StartupApproved: páros első bájt = engedélyezve)
function Test-StartupApproved([string]$Hive, [string]$Sub, [string]$Name) {
    $key = '{0}:\{1}\{2}' -f $Hive, $script:ApprovedBase, $Sub
    $p = Get-ItemProperty -LiteralPath $key -Name $Name -ErrorAction SilentlyContinue
    if ($p) {
        $v = $p.$Name
        if ($v -is [byte[]] -and $v.Length -gt 0) { return (($v[0] -band 1) -eq 0) }
    }
    return $true
}

# A felhasználói mappák helyett környezeti változók, hogy a friss gépen (más felhasználónévvel) is jó legyen
function ConvertTo-PortableCommand([string]$Command) {
    $c = $Command
    $pairs = @(
        @('LOCALAPPDATA', $env:LOCALAPPDATA), @('APPDATA', $env:APPDATA), @('USERPROFILE', $env:USERPROFILE),
        @('ProgramFiles(x86)', ${env:ProgramFiles(x86)}), @('ProgramFiles', $env:ProgramFiles),
        @('ProgramData', $env:ProgramData), @('SystemRoot', $env:SystemRoot)
    )
    foreach ($pair in $pairs) {
        if ($pair[1]) { $c = [regex]::Replace($c, [regex]::Escape([string]$pair[1]), ('%' + $pair[0] + '%'), [Text.RegularExpressions.RegexOptions]::IgnoreCase) }
    }
    return $c
}

function Get-StartupEntries {
    $res = New-Object System.Collections.ArrayList
    $runs = @(
        @{ Loc = 'HKCU';   Hive = 'HKCU'; Sub = 'Run';   Path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' }
        @{ Loc = 'HKLM';   Hive = 'HKLM'; Sub = 'Run';   Path = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run' }
        @{ Loc = 'HKLM32'; Hive = 'HKLM'; Sub = 'Run32'; Path = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' }
    )
    foreach ($r in $runs) {
        $k = Get-Item -LiteralPath $r.Path -ErrorAction SilentlyContinue
        if (-not $k) { continue }
        foreach ($n in @($k.GetValueNames())) {
            if (-not $n) { continue }
            $cmd = [string]$k.GetValue($n, '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            [void]$res.Add([pscustomobject]@{ Name = $n; Location = $r.Loc; Command = (ConvertTo-PortableCommand $cmd); Enabled = (Test-StartupApproved $r.Hive $r.Sub $n) })
        }
    }
    $folders = @(
        @{ Loc = 'StartupUser';   Hive = 'HKCU'; Dir = [Environment]::GetFolderPath('Startup') }
        @{ Loc = 'StartupCommon'; Hive = 'HKLM'; Dir = [Environment]::GetFolderPath('CommonStartup') }
    )
    foreach ($sf in $folders) {
        if (-not $sf.Dir -or -not (Test-Path -LiteralPath $sf.Dir)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $sf.Dir -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
            [void]$res.Add([pscustomobject]@{ Name = $f.Name; Location = $sf.Loc; Command = ''; Enabled = (Test-StartupApproved $sf.Hive 'StartupFolder' $f.Name) })
        }
    }
    return $res
}

function Add-StartupItem([string]$Name, [string]$Location, [string]$Command, [bool]$Enabled) {
    $list = Ctl 'StartupList'
    foreach ($it in $list.Items) { if ([string]$it.Tag.Name -ieq $Name) { return $false } }
    if (-not $Location) { $Location = 'Run' }
    $cb = New-Object System.Windows.Controls.CheckBox
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text $Name))
    $where = [string]$script:StartupLocNames[$Location]
    if (-not $where) { $where = $Location }
    $detail = if ($Command) { "$where – $Command" } else { $where }
    $d = New-Text $detail '#777777' -Size 11
    $d.MaxWidth = 700
    [void]$sp.Children.Add($d)
    $cb.Content = $sp
    $cb.Tag = [pscustomobject]@{ Name = $Name; Location = $Location; Command = $Command }
    $cb.IsChecked = $Enabled
    $cb.ToolTip = 'Pipa = induljon el a géppel, üres = ne induljon'
    $cb.Margin = New-Th 0 2 0 2
    [void]$list.Items.Add($cb)
    return $true
}

(Ctl 'StartupScan').Add_Click({
    $st = Ctl 'StartupStatus'
    try {
        $items = @(Get-StartupEntries)
        $new = 0
        foreach ($s in $items) { if (Add-StartupItem -Name $s.Name -Location $s.Location -Command $s.Command -Enabled ([bool]$s.Enabled)) { $new++ } }
        $on = @($items | Where-Object { $_.Enabled }).Count
        $st.Text = "$($items.Count) bejegyzés ($on engedélyezve, $($items.Count - $on) letiltva); $new új került a listába. Ami ne változzon, azt töröld a listából."
    } catch {
        $st.Text = "Hiba a beolvasásnál: $($_.Exception.Message)"
    }
})
function Add-ManualStartup {
    $box = Ctl 'StartupManual'
    $t = $box.Text.Trim()
    if (-not $t) { return }
    if (-not (Add-StartupItem -Name $t -Location 'Run' -Command '' -Enabled $false)) { (Ctl 'StartupStatus').Text = "Már szerepel a listában: $t" }
    $box.Text = ''
}
(Ctl 'StartupAdd').Add_Click({ try { Add-ManualStartup } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' } })
(Ctl 'StartupManual').Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { try { Add-ManualStartup } catch { } }
})
(Ctl 'StartupRemove').Add_Click({
    $lb = Ctl 'StartupList'
    if ($lb.SelectedIndex -ge 0) { $lb.Items.RemoveAt($lb.SelectedIndex) }
})

# ============================================================
# VS Code bővítmények
# ============================================================
$script:VsIdPattern = '^[A-Za-z0-9][A-Za-z0-9-]*\.[A-Za-z0-9][A-Za-z0-9._-]*$'
function Add-VsItem([string]$Id, [bool]$Checked) {
    $list = Ctl 'VsList'
    foreach ($it in $list.Items) {
        if ([string]$it.Tag -ieq $Id) { if ($Checked) { $it.IsChecked = $true }; return $false }
    }
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $Id
    $cb.Tag = $Id
    $cb.IsChecked = $Checked
    [void]$list.Items.Add($cb)
    return $true
}
function Get-LocalVsCodeCli {
    $c = Get-Command code.cmd -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($c) { return $c.Source }
    foreach ($p in @("$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd", "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd")) {
        if (Test-Path $p) { return $p }
    }
    return $null
}
(Ctl 'VsScan').Add_Click({
    $st = Ctl 'VsStatus'
    try {
        $code = Get-LocalVsCodeCli
        if (-not $code) { $st.Text = 'Ezen a gépen nem találom a VS Code-ot (code.cmd).'; return }
        $win.Cursor = [System.Windows.Input.Cursors]::Wait
        $ErrorActionPreference = 'Continue'   # a VS Code figyelmeztetései (stderr) ne szakítsák meg
        $found = @(& $code --list-extensions 2>$null | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ -match $script:VsIdPattern })
        $new = 0
        foreach ($x in $found) { if (Add-VsItem -Id $x -Checked $true) { $new++ } }
        $st.Text = "$($found.Count) bővítményt találtam, $new új került a listába (bepipálva)."
    } catch {
        $st.Text = "Nem sikerült beolvasni: $($_.Exception.Message)"
    } finally {
        $win.Cursor = $null
    }
})
function Add-ManualVs {
    $box = Ctl 'VsManual'
    $t = $box.Text.Trim()
    if (-not $t) { return }
    if ($t -notmatch $script:VsIdPattern) {
        Show-Msg "Ismeretlen formátum: $t`n`nA bővítmény azonosítója kiado.nev alakú, pl. ms-python.python (a VS Code-ban a bővítmény oldalán, vagy a Marketplace címében: itemName=...)." 'Hibás azonosító'
        return
    }
    [void](Add-VsItem -Id $t -Checked $true)
    $box.Text = ''
}
(Ctl 'VsAdd').Add_Click({ try { Add-ManualVs } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' } })
(Ctl 'VsManual').Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { try { Add-ManualVs } catch { } }
})
(Ctl 'VsRemove').Add_Click({
    $lb = Ctl 'VsList'
    if ($lb.SelectedIndex -ge 0) { $lb.Items.RemoveAt($lb.SelectedIndex) }
})
(Ctl 'VsAll').Add_Click({ foreach ($it in (Ctl 'VsList').Items) { $it.IsChecked = $true } })
(Ctl 'VsNone').Add_Click({ foreach ($it in (Ctl 'VsList').Items) { $it.IsChecked = $false } })

# ============================================================
# Rendszer: energiaséma gyorsgombok
# ============================================================
function Set-PowerFields([string]$Plan, [int]$MonAC, [int]$SlpAC, [int]$MonDC, [int]$SlpDC) {
    Set-ComboTag (Ctl 'PowerPlan') $Plan
    (Ctl 'MonitorAC').Text = [string]$MonAC
    (Ctl 'SleepAC').Text = [string]$SlpAC
    (Ctl 'MonitorDC').Text = [string]$MonDC
    (Ctl 'SleepDC').Text = [string]$SlpDC
}
(Ctl 'PresetDesktop').Add_Click({ Set-PowerFields 'UltimatePerformance' 0 0 10 30 })
(Ctl 'PresetLaptop').Add_Click({ Set-PowerFields 'Balanced' 10 30 5 15 })

# ============================================================
# Hálózat: a mostani Wi-Fi átvétele (netsh profil export, nyelvfüggetlen XML)
# ============================================================
function Get-CurrentWifi {
    $ErrorActionPreference = 'Continue'
    $lines = @(& netsh.exe wlan show interfaces 2>$null)
    $ssid = $null
    foreach ($l in $lines) { if ([string]$l -match '^\s*SSID\s*:\s*(.+?)\s*$') { $ssid = $Matches[1]; break } }
    if (-not $ssid) { throw 'Ez a gép most nem csatlakozik Wi-Fi hálózathoz.' }
    $profileName = $ssid
    foreach ($l in $lines) { if ([string]$l -match '^\s*Profil[e]?\s*:\s*(.+?)\s*$') { $profileName = $Matches[1]; break } }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-wifi-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        & netsh.exe wlan export profile "name=$profileName" key=clear "folder=$tmp" 2>$null | Out-Null
        $file = Get-ChildItem -LiteralPath $tmp -Filter '*.xml' -File | Select-Object -First 1
        if (-not $file) { throw "Nem sikerült kiolvasni a(z) '$profileName' Wi-Fi profilt." }
        $x = New-Object System.Xml.XmlDocument
        $x.Load($file.FullName)
        $ns = New-Object System.Xml.XmlNamespaceManager($x.NameTable)
        $ns.AddNamespace('w', 'http://www.microsoft.com/networking/WLAN/profile/v1')
        $nameNode = $x.SelectSingleNode('//w:SSIDConfig/w:SSID/w:name', $ns)
        $authNode = $x.SelectSingleNode('//w:authEncryption/w:authentication', $ns)
        $keyNode = $x.SelectSingleNode('//w:sharedKey/w:keyMaterial', $ns)
        $protNode = $x.SelectSingleNode('//w:sharedKey/w:protected', $ns)
        $nbNode = $x.SelectSingleNode('//w:SSIDConfig/w:nonBroadcast', $ns)
        $key = ''
        if ($keyNode -and -not ($protNode -and $protNode.InnerText -eq 'true')) { $key = $keyNode.InnerText }
        return [pscustomobject]@{
            Ssid   = $(if ($nameNode) { $nameNode.InnerText } else { $ssid })
            Auth   = $(if ($authNode) { $authNode.InnerText } else { '' })
            Key    = $key
            Hidden = [bool]($nbNode -and $nbNode.InnerText -eq 'true')
        }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
(Ctl 'WifiRead').Add_Click({
    $st = Ctl 'WifiStatus'
    try {
        $w = Get-CurrentWifi
        (Ctl 'WifiSsid').Text = $w.Ssid
        (Ctl 'WifiHidden').IsChecked = $w.Hidden
        $known = @('WPA2PSK', 'WPA3SAE', 'open')
        $note = ''
        if ($known -contains $w.Auth) { Set-ComboTag (Ctl 'WifiAuth') $w.Auth }
        else { Set-ComboTag (Ctl 'WifiAuth') 'WPA2PSK'; $note = " A biztonsági típusa ($($w.Auth)) nem választható, WPA2-Personal lett – ellenőrizd." }
        if ($w.Key) {
            (Ctl 'WifiPassword').Password = $w.Key
            $st.Text = "Átvéve: $($w.Ssid), jelszóval.$note"
        } elseif ($w.Auth -eq 'open') {
            (Ctl 'WifiPassword').Password = ''
            $st.Text = "Átvéve: $($w.Ssid) (nyílt hálózat).$note"
        } else {
            $st.Text = "Átvéve: $($w.Ssid), de a jelszót nem tudtam kiolvasni (rendszergazdaként futtatva megy) – írd be kézzel.$note"
        }
    } catch {
        $st.Text = $_.Exception.Message
    }
})

function Find-WindowsIso {
    $dl = Join-Path $env:USERPROFILE 'Downloads'
    try { $sp = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path; if ($sp) { $dl = $sp } } catch { }
    $iso = Get-ChildItem -Path $dl -Filter 'Win11*.iso' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($iso) { return $iso.FullName }
    return $null
}

# ============================================================
# Állapot betöltése / alapértékek ($State = $null -> a katalógus alapértékei)
# ============================================================
function Set-UiState($State) {
    # Programok
    $appStates = @{}
    if (Test-StateProp $State 'AppStates') { foreach ($pp in $State.AppStates.PSObject.Properties) { $appStates[$pp.Name] = [bool]$pp.Value } }
    foreach ($app in $catalog.Apps) {
        $cb = $script:AppById[$app.Id]
        $cb.Content = $app.Name
        $cb.ToolTip = $app.Id
        $cb.IsChecked = if ($appStates.ContainsKey($app.Id)) { $appStates[$app.Id] } else { [bool]$app.Default }
    }
    Remove-FoundGroup
    if (Test-StateProp $State 'ExtraApps') {
        foreach ($x in @($State.ExtraApps)) {
            $xid = [string]$x.Id
            if ($xid -and -not $script:AppById.ContainsKey($xid)) { Add-FoundApp -Id $xid -Name ([string]$x.Name) -Checked $true }
        }
    }
    # Office
    $of = $null
    if (Test-StateProp $State 'Office') { $of = $State.Office }
    (Ctl 'OfficeEnabled').IsChecked = if ($of) { [bool]$of.Enabled } else { $true }
    $selProd = [string](($catalog.OfficeProducts | Where-Object { $_.Default } | Select-Object -First 1).Id)
    if ($of -and $of.Product -and ($script:ProdIds -contains [string]$of.Product)) { $selProd = [string]$of.Product }
    (Ctl 'OfficeProduct').SelectedIndex = [Math]::Max(0, [array]::IndexOf([object[]]$script:ProdIds, [object]$selProd))
    foreach ($cb in $script:LangChecks) {
        $cb.IsChecked = if ($of -and $null -ne $of.Languages) { @($of.Languages) -contains [string]$cb.Tag } else { [bool]$script:LangDefaults[[string]$cb.Tag] }
    }
    foreach ($cb in $script:OfficeAppChecks) {
        $cb.IsChecked = if ($of -and $null -ne $of.Apps) { @($of.Apps) -contains [string]$cb.Tag } else { [bool]$script:OfficeAppDefaults[[string]$cb.Tag] }
    }
    # Egyéb
    (Ctl 'CanonPrinter').IsChecked = if (Test-StateProp $State 'Canon') { [bool]$State.Canon } else { $true }
    (Ctl 'UnpinStore').IsChecked = if (Test-StateProp $State 'UnpinStore') { [bool]$State.UnpinStore } else { $true }
    (Ctl 'UnpinEdge').IsChecked = if (Test-StateProp $State 'UnpinEdge') { [bool]$State.UnpinEdge } else { $true }
    (Ctl 'WallpaperUrl').Text = if (Test-StateProp $State 'WallpaperUrl') { [string]$State.WallpaperUrl } else { '' }
    $defSsh = Join-Path $env:USERPROFILE '.ssh'
    (Ctl 'SshFolder').Text = if (Test-StateProp $State 'SshFolder') { [string]$State.SshFolder } elseif (Test-Path $defSsh) { $defSsh } else { '' }
    # Fiók és ISO
    (Ctl 'AccountName').Text = if ((Test-StateProp $State 'AccountName') -and $State.AccountName) { [string]$State.AccountName } else { $env:USERNAME }
    # Jelszavak, kulcsok (titkosítva tárolva, ha engedted)
    $sec = $null
    if (Test-StateProp $State 'Secrets') { $sec = $State.Secrets }
    (Ctl 'RememberSecrets').IsChecked = if (Test-StateProp $State 'RememberSecrets') { [bool]$State.RememberSecrets } else { $true }
    (Ctl 'AccountPassword').Password = if ($sec) { Unprotect-Secret ([string]$sec.Account) } else { '' }
    (Ctl 'WifiPassword').Password = if ($sec) { Unprotect-Secret ([string]$sec.Wifi) } else { '' }
    (Ctl 'TsAuthKey').Password = if ($sec) { Unprotect-Secret ([string]$sec.Tailscale) } else { '' }
    $iso = $null
    if ((Test-StateProp $State 'WindowsIso') -and $State.WindowsIso -and (Test-Path ([string]$State.WindowsIso))) { $iso = [string]$State.WindowsIso }
    if (-not $iso) { $iso = Find-WindowsIso }
    (Ctl 'WindowsIso').Text = if ($iso) { $iso } else { '' }
    # Saját scriptek: elmentett sorrend + pipák, az új scriptek a végére, bepipálva
    $customList = Ctl 'CustomList'
    $customList.Items.Clear()
    $files = @(Get-ChildItem -Path (Join-Path $RepoRoot 'custom') -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.Name })
    $order = New-Object System.Collections.ArrayList
    if (Test-StateProp $State 'CustomState') {
        foreach ($cs in @($State.CustomState)) {
            $n = [string]$cs.Name
            if ($files -contains $n -and -not ($order | Where-Object { $_.Name -eq $n })) { [void]$order.Add([pscustomobject]@{ Name = $n; Checked = [bool]$cs.Checked }) }
        }
    }
    foreach ($f in $files) {
        if (-not ($order | Where-Object { $_.Name -eq $f })) { [void]$order.Add([pscustomobject]@{ Name = $f; Checked = $true }) }
    }
    foreach ($item in $order) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = $item.Name; $cb.Tag = $item.Name; $cb.IsChecked = $item.Checked
        [void]$customList.Items.Add($cb)
    }
    (Ctl 'CustomEmpty').Visibility = if ($files.Count -gt 0) { 'Collapsed' } else { 'Visible' }
    # Git és GitHub (alapértékek: a mostani gép git beállítása és ennek a repónak a tulajdonosa)
    $gs = $null
    if (Test-StateProp $State 'Git') { $gs = $State.Git }
    (Ctl 'GitName').Text = if ($gs) { [string]$gs.Name } else { Get-LocalGitConfig 'user.name' }
    (Ctl 'GitEmail').Text = if ($gs) { [string]$gs.Email } else { Get-LocalGitConfig 'user.email' }
    (Ctl 'GitHubUser').Text = if ($gs -and $gs.User) { [string]$gs.User } else { Get-DefaultGitHubUser }
    $https = [bool]($gs -and [string]$gs.Method -eq 'HTTPS')
    (Ctl 'GitHttps').IsChecked = $https
    (Ctl 'GitSsh').IsChecked = (-not $https)
    (Ctl 'GitCloneDir').Text = if ($gs -and $gs.CloneDir) { [string]$gs.CloneDir } else { '%USERPROFILE%\repositories' }
    (Ctl 'RepoList').Items.Clear()
    if ($gs -and $null -ne $gs.RepoItems) {
        foreach ($ri in @($gs.RepoItems | Where-Object { $_ })) {
            if ($ri.Spec) { Add-RepoItem -Spec ([string]$ri.Spec) -Label ([string]$ri.Label) -Checked ([bool]$ri.Checked) }
        }
    }
    (Ctl 'RepoStatus').Text = ''
    # Windows beállítások (Win11Debloat): az elmentett, különben a repó config\debloat.json-ja
    if ((Test-StateProp $State 'Debloat') -and $State.Debloat) { Set-DebloatUi $State.Debloat } else { Set-DebloatUi $script:DebloatDefaults }
    # Indítópult
    (Ctl 'StartupList').Items.Clear()
    (Ctl 'StartupStatus').Text = ''
    if (Test-StateProp $State 'StartupItems') {
        foreach ($si in @($State.StartupItems | Where-Object { $_ -and $_.Name })) {
            [void](Add-StartupItem -Name ([string]$si.Name) -Location ([string]$si.Location) -Command ([string]$si.Command) -Enabled ([bool]$si.Enabled))
        }
    }
    # VS Code
    (Ctl 'VsList').Items.Clear()
    (Ctl 'VsStatus').Text = ''
    if (Test-StateProp $State 'VsExtensions') {
        foreach ($ve in @($State.VsExtensions | Where-Object { $_ -and $_.Id })) { [void](Add-VsItem -Id ([string]$ve.Id) -Checked ([bool]$ve.Checked)) }
    }
    # Rendszer
    (Ctl 'ComputerName').Text = if (Test-StateProp $State 'ComputerName') { [string]$State.ComputerName } else { '' }
    $pw = $script:BaseCfg.Power
    if ((Test-StateProp $State 'Power') -and $State.Power) { $pw = $State.Power }
    Set-PowerFields ([string]$pw.Plan) ([int]$pw.MonitorAC) ([int]$pw.SleepAC) ([int]$pw.MonitorDC) ([int]$pw.SleepDC)
    $wu = $script:BaseCfg.WindowsUpdate
    if ((Test-StateProp $State 'WindowsUpdate') -and $State.WindowsUpdate) { $wu = $State.WindowsUpdate }
    (Ctl 'WuEnabled').IsChecked = [bool]$wu.Enabled
    (Ctl 'WuAtStart').IsChecked = [bool]$wu.AtStart
    (Ctl 'WuMaxPasses').Text = [string][int]$wu.MaxPasses
    $rr = $script:BaseCfg.RefreshRate
    if ((Test-StateProp $State 'RefreshRate') -and $State.RefreshRate) { $rr = $State.RefreshRate }
    (Ctl 'RefreshEnabled').IsChecked = [bool]$rr.Enabled
    (Ctl 'RefreshAC').Text = [string][int]$rr.AC
    (Ctl 'RefreshDC').Text = [string][int]$rr.DC
    # Hálózat
    $wf = $null
    if (Test-StateProp $State 'Wifi') { $wf = $State.Wifi }
    (Ctl 'WifiSsid').Text = if ($wf) { [string]$wf.Ssid } else { '' }
    Set-ComboTag (Ctl 'WifiAuth') $(if ($wf -and $wf.Auth) { [string]$wf.Auth } else { 'WPA2PSK' })
    (Ctl 'WifiHidden').IsChecked = [bool]($wf -and $wf.Hidden)
    (Ctl 'WifiStatus').Text = ''
    $ts = $null
    if (Test-StateProp $State 'Tailscale') { $ts = $State.Tailscale }
    (Ctl 'TsUnattended').IsChecked = if ($ts) { [bool]$ts.Unattended } else { [bool]$script:BaseCfg.Tailscale.Unattended }
    (Ctl 'TsExtraArgs').Text = if ($ts) { [string]$ts.ExtraArgs } else { [string]$script:BaseCfg.Tailscale.ExtraArgs }
    # Start menü és tálca
    (Ctl 'PinList').Items.Clear()
    (Ctl 'PinStatus').Text = ''
    if (Test-StateProp $State 'PinItems') {
        foreach ($pi in @($State.PinItems | Where-Object { $_ -and $_.Name })) {
            $pd = [pscustomobject]@{ Name = [string]$pi.Name; Kind = [string]$pi.Kind; Link = [string]$pi.Link; AppId = [string]$pi.AppId }
            [void](Add-PinItem -Data $pd -Start ([bool]$pi.Start) -Taskbar ([bool]$pi.Taskbar))
        }
    }
    (Ctl 'TaskbarReplace').IsChecked = if (Test-StateProp $State 'TaskbarReplace') { [bool]$State.TaskbarReplace } else { [bool]$script:BaseCfg.Pins.TaskbarReplace }
}

function Save-UiState($Prof) {
    $appStates = [ordered]@{}
    $extra = @()
    foreach ($cb in $script:AppChecks) {
        $id = [string]$cb.Tag
        if ($script:CatalogNames.ContainsKey($id)) { $appStates[$id] = [bool]$cb.IsChecked }
        elseif ($cb.IsChecked) {
            $n = [string]$cb.Content
            if ($n.StartsWith($script:Mark)) { $n = $n.Substring($script:Mark.Length) }
            $extra += [ordered]@{ Id = $id; Name = $n }
        }
    }
    $customState = @(foreach ($it in (Ctl 'CustomList').Items) { [ordered]@{ Name = [string]$it.Tag; Checked = [bool]$it.IsChecked } })
    $state = [ordered]@{
        AppStates    = $appStates
        ExtraApps    = $extra
        Office       = $Prof.Office
        Canon        = [bool]$Prof.Printer.Canon
        UnpinStore   = [bool](Ctl 'UnpinStore').IsChecked
        UnpinEdge    = [bool](Ctl 'UnpinEdge').IsChecked
        WallpaperUrl = (Ctl 'WallpaperUrl').Text.Trim()   # URL vagy egy kép útja
        SshFolder    = (Ctl 'SshFolder').Text.Trim()
        AccountName  = $Prof.AccountName
        WindowsIso   = $Prof.WindowsIso
        CustomState  = $customState
        Git          = [ordered]@{
            Name      = $Prof.Git.Name
            Email     = $Prof.Git.Email
            User      = $Prof.Git.User
            Method    = $Prof.Git.Method
            CloneDir  = $Prof.Git.CloneDir
            RepoItems = @(foreach ($it in (Ctl 'RepoList').Items) { [ordered]@{ Spec = [string]$it.Tag; Label = [string]$it.Content; Checked = [bool]$it.IsChecked } })
        }
        Debloat       = $Prof.Debloat
        StartupItems  = @(foreach ($it in (Ctl 'StartupList').Items) {
            [ordered]@{ Name = [string]$it.Tag.Name; Location = [string]$it.Tag.Location; Command = [string]$it.Tag.Command; Enabled = [bool]$it.IsChecked }
        })
        VsExtensions  = @(foreach ($it in (Ctl 'VsList').Items) { [ordered]@{ Id = [string]$it.Tag; Checked = [bool]$it.IsChecked } })
        PinItems      = @(foreach ($r in (Ctl 'PinList').Items) {
            $pd = $r.Tag.Data
            [ordered]@{ Name = [string]$pd.Name; Kind = [string]$pd.Kind; Link = [string]$pd.Link; AppId = [string]$pd.AppId; Start = [bool]$r.Tag.Start.IsChecked; Taskbar = [bool]$r.Tag.Taskbar.IsChecked }
        })
        TaskbarReplace = [bool](Ctl 'TaskbarReplace').IsChecked
        ComputerName  = $Prof.ComputerName
        Power         = $Prof.Power
        WindowsUpdate = $Prof.WindowsUpdate
        RefreshRate   = $Prof.RefreshRate
        Wifi          = [ordered]@{ Ssid = $Prof.Wifi.Ssid; Auth = $Prof.Wifi.Auth; Hidden = $Prof.Wifi.Hidden }
        Tailscale     = [ordered]@{ Unattended = $Prof.Tailscale.Unattended; ExtraArgs = $Prof.Tailscale.ExtraArgs }
        RememberSecrets = [bool](Ctl 'RememberSecrets').IsChecked
        Secrets       = $null
    }
    if ($state.RememberSecrets) {
        $state.Secrets = [ordered]@{
            Account   = Protect-Secret $Prof.AccountPassword
            Wifi      = Protect-Secret $Prof.Wifi.Password
            Tailscale = Protect-Secret $Prof.Tailscale.AuthKey
        }
    }
    $dir = Split-Path -Parent $statePath
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [IO.File]::WriteAllText($statePath, ($state | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
}

# ============================================================
# A gépen lévő programok beolvasása (háttérben, hogy az ablak ne fagyjon le)
# ============================================================
$scanTemplate = @'
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$out = '__OUT__'
$exp = Join-Path $env:TEMP ('winsetup-export-' + [guid]::NewGuid().ToString('N') + '.json')
$ids = @()
try {
    & winget.exe export -o $exp --source winget --accept-source-agreements --disable-interactivity *> $null
    if (Test-Path $exp) {
        $j = [IO.File]::ReadAllText($exp, [Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($s in @($j.Sources)) { foreach ($pk in @($s.Packages)) { if ($pk.PackageIdentifier) { $ids += [string]$pk.PackageIdentifier } } }
    }
} catch { } finally { Remove-Item -LiteralPath $exp -Force -ErrorAction SilentlyContinue }
# Futtatókörnyezetek, rendszerkomponensek és a setup által külön kezelt dolgok kihagyása
$skip = '^Microsoft\.(VCRedist|DotNet|WindowsAppRuntime|UI\.Xaml|VCLibs|AppInstaller|DesktopAppInstaller|Edge|Office|OneDrive|WindowsSDK)'
$ids = @($ids | Where-Object { $_ -notmatch $skip } | Sort-Object -Unique)
$lines = @()
if ($ids.Count -gt 0) { try { $lines = @(& winget.exe list --source winget --accept-source-agreements --disable-interactivity 2>$null) } catch { } }
$res = @(foreach ($id in $ids) {
    $name = $null
    foreach ($l in $lines) {
        $line = [string]$l
        $i = $line.IndexOf($id, [StringComparison]::OrdinalIgnoreCase)
        if ($i -gt 0 -and $line[$i - 1] -eq ' ' -and ($line.Length -eq ($i + $id.Length) -or $line[$i + $id.Length] -eq ' ')) {
            $pre = ($line.Substring(0, $i) -split "`r")[-1]
            $name = ($pre -replace '[\x00-\x1F]', '').Trim()
            break
        }
    }
    if (-not $name) { $name = ($id -split '\.', 2)[-1] }
    [pscustomobject]@{ Id = $id; Name = $name }
})
[IO.File]::WriteAllText($out, (ConvertTo-Json -InputObject $res -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
'@

function Import-ScanResult([string]$Path) {
    if (-not (Test-Path $Path)) { throw 'A beolvasás nem adott eredményt (elérhető a winget ezen a gépen?).' }
    $raw = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $found = $null
    if ($raw.Trim()) { $found = ConvertFrom-Json -InputObject $raw }
    $items = @($found | Where-Object { $_ })
    $inCat = 0; $new = 0; $total = 0
    foreach ($f in $items) {
        $id = [string]$f.Id
        if (-not $id) { continue }
        $total++
        $name = [string]$f.Name
        if (-not $name) { $name = $id }
        if (-not $script:AppById.ContainsKey($id)) {
            Add-FoundApp -Id $id -Name $name -Checked $false
            $new++
        } elseif ($script:CatalogNames.ContainsKey($id)) {
            $inCat++
        }
        $cb = $script:AppById[$id]
        $text = [string]$cb.Content
        if (-not $text.StartsWith($script:Mark)) { $cb.Content = $script:Mark + $text }
        $cb.ToolTip = "$id – ezen a gépen telepítve van"
    }
    if ($total -eq 0) {
        (Ctl 'ScanStatus').Text = 'Nem találtam programot. Elérhető a winget ezen a gépen? (Próbáld ki egy PowerShellben: winget list)'
        return
    }
    (Ctl 'ScanStatus').Text = "Ezen a gépen $total winget-es programot találtam: $inCat a listában ($($script:Mark.Trim()) jellel), $new új – ezek alul, külön csoportban, kipipálhatók."
}

$script:ScanProc = $null
$script:ScanOut = $null
$script:ScanStarted = $null
$script:ScanTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ScanTimer.Interval = [TimeSpan]::FromMilliseconds(700)
$script:ScanTimer.Add_Tick({
    try {
        if (-not $script:ScanProc) { $script:ScanTimer.Stop(); return }
        if (-not $script:ScanProc.HasExited) {
            if (((Get-Date) - $script:ScanStarted).TotalMinutes -gt 5) {
                try { $script:ScanProc.Kill() } catch { }
                $script:ScanTimer.Stop()
                (Ctl 'ScanApps').IsEnabled = $true
                (Ctl 'ScanStatus').Text = 'A beolvasás túl sokáig tartott, megszakítottam.'
            }
            return
        }
        $script:ScanTimer.Stop()
        (Ctl 'ScanApps').IsEnabled = $true
        Import-ScanResult -Path $script:ScanOut
    } catch {
        (Ctl 'ScanStatus').Text = "Hiba a beolvasásnál: $($_.Exception.Message)"
    } finally {
        if ($script:ScanProc -and $script:ScanProc.HasExited -and $script:ScanOut) {
            Remove-Item -LiteralPath $script:ScanOut -Force -ErrorAction SilentlyContinue
        }
    }
})
(Ctl 'ScanApps').Add_Click({
    try {
        $script:ScanOut = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-scan-' + [guid]::NewGuid().ToString('N') + '.json')
        $code = $scanTemplate.Replace('__OUT__', $script:ScanOut.Replace("'", "''"))
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code))
        $script:ScanProc = Start-Process -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc) -WindowStyle Hidden -PassThru
        $script:ScanStarted = Get-Date
        (Ctl 'ScanApps').IsEnabled = $false
        (Ctl 'ScanStatus').Text = 'Beolvasás folyamatban (winget, kb. fél-egy perc)…'
        $script:ScanTimer.Start()
    } catch {
        (Ctl 'ScanStatus').Text = "Nem sikerült elindítani a beolvasást: $($_.Exception.Message)"
    }
})

# ============================================================
# Tallózók, saját scriptek sorrendje
# ============================================================
(Ctl 'BrowseIso').Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'ISO fájl (*.iso)|*.iso'
    if ($dlg.ShowDialog() -eq 'OK') { (Ctl 'WindowsIso').Text = $dlg.FileName }
})
(Ctl 'BrowseWallpaper').Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'Képek (*.jpg;*.jpeg;*.png;*.bmp)|*.jpg;*.jpeg;*.png;*.bmp'
    $dlg.Title = 'Válaszd ki a háttérképet'
    $cur = (Ctl 'WallpaperUrl').Text.Trim()
    if ($cur -and $cur -notmatch '^https?://' -and (Test-Path -LiteralPath $cur)) { $dlg.InitialDirectory = Split-Path -Parent $cur }
    else { $dlg.InitialDirectory = [Environment]::GetFolderPath('MyPictures') }
    if ($dlg.ShowDialog() -eq 'OK') { (Ctl 'WallpaperUrl').Text = $dlg.FileName }
})
(Ctl 'BrowseSsh').Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Válaszd ki az .ssh mappát'
    $cur = (Ctl 'SshFolder').Text
    if ($cur -and (Test-Path $cur)) { $dlg.SelectedPath = $cur }
    if ($dlg.ShowDialog() -eq 'OK') { (Ctl 'SshFolder').Text = $dlg.SelectedPath }
})
function Move-CustomItem([int]$Delta) {
    $lb = Ctl 'CustomList'
    $i = $lb.SelectedIndex
    if ($i -lt 0) { return }
    $j = $i + $Delta
    if ($j -lt 0 -or $j -ge $lb.Items.Count) { return }
    $item = $lb.Items[$i]
    $lb.Items.RemoveAt($i)
    $lb.Items.Insert($j, $item)
    $lb.SelectedIndex = $j
}
(Ctl 'CustomUp').Add_Click({ Move-CustomItem -1 })
(Ctl 'CustomDown').Add_Click({ Move-CustomItem 1 })

# ============================================================
# Git és GitHub
# ============================================================
function Add-RepoItem([string]$Spec, [string]$Label, [bool]$Checked) {
    $list = Ctl 'RepoList'
    foreach ($it in $list.Items) {
        if ([string]$it.Tag -ieq $Spec) { if ($Checked) { $it.IsChecked = $true }; return }
    }
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = if ($Label) { $Label } else { $Spec }
    $cb.Tag = $Spec
    $cb.IsChecked = $Checked
    [void]$list.Items.Add($cb)
}

# A GitHub felhasználónév alapértéke: ennek a windows-setup repónak az origin címéből
function Get-DefaultGitHubUser {
    try {
        $cfgFile = Join-Path $RepoRoot '.git\config'
        if (Test-Path $cfgFile) {
            $m = [regex]::Match((Get-Content -Path $cfgFile -Raw), 'github\.com[:/]([A-Za-z0-9-]+)/')
            if ($m.Success) { return $m.Groups[1].Value }
        }
    } catch { }
    return ''
}

# A mostani gép git beállítása (a név/e-mail alapértékéhez)
function Get-LocalGitConfig([string]$Key) {
    try {
        $g = Get-Command git.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($g) {
            $v = (& $g.Source config --global --get $Key 2>$null | Out-String).Trim()
            if ($LASTEXITCODE -eq 0) { return $v }
        }
    } catch { }
    return ''
}

# Repók listája: a gh CLI-vel (ha be vagy jelentkezve, a privátakat is), különben a GitHub API-ból (csak publikus)
function Get-GitHubRepos([string]$User) {
    $gh = Get-Command gh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($gh) {
        try {
            $json = (& $gh.Source repo list $User --limit 300 --json nameWithOwner,isPrivate 2>$null | Out-String)
            if ($LASTEXITCODE -eq 0 -and $json.Trim()) {
                $items = ConvertFrom-Json -InputObject $json
                $list = @($items | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ Name = [string]$_.nameWithOwner; Private = [bool]$_.isPrivate } })
                return [pscustomobject]@{ Source = 'gh'; Repos = $list }
            }
        } catch { }
    }
    $all = @()
    for ($page = 1; $page -le 5; $page++) {
        $r = Invoke-WebRequest -Uri "https://api.github.com/users/$User/repos?per_page=100&page=$page&sort=updated" -UseBasicParsing -TimeoutSec 20 -UserAgent 'WinSetup'
        $batch = ConvertFrom-Json -InputObject $r.Content
        $arr = @($batch | Where-Object { $_ })
        if ($arr.Count -eq 0) { break }
        $all += @($arr | ForEach-Object { [pscustomobject]@{ Name = [string]$_.full_name; Private = [bool]$_.private } })
        if ($arr.Count -lt 100) { break }
    }
    return [pscustomobject]@{ Source = 'api'; Repos = $all }
}

(Ctl 'FetchRepos').Add_Click({
    $status = Ctl 'RepoStatus'
    try {
        $user = (Ctl 'GitHubUser').Text.Trim()
        if ($user -notmatch '^[A-Za-z0-9-]+$') { $status.Text = 'Előbb add meg a GitHub felhasználóneved.'; return }
        $win.Cursor = [System.Windows.Input.Cursors]::Wait
        $res = Get-GitHubRepos $user
        $new = 0
        foreach ($r in @($res.Repos)) {
            $exists = $false
            foreach ($it in (Ctl 'RepoList').Items) { if ([string]$it.Tag -ieq $r.Name) { $exists = $true; break } }
            if (-not $exists) {
                $label = if ($r.Private) { "$($r.Name)  (privát)" } else { $r.Name }
                Add-RepoItem -Spec $r.Name -Label $label -Checked $false
                $new++
            }
        }
        $src = if ($res.Source -eq 'gh') { 'a gh CLI-vel (a privát repóidat is)' } else { 'a GitHub API-ból (csak a publikusakat; a privátakat add hozzá alul kézzel)' }
        $status.Text = "$(@($res.Repos).Count) repót találtam $src; $new új került a listába, kipipálatlanul."
    } catch {
        $status.Text = "Nem sikerült lekérni: $($_.Exception.Message)"
    } finally {
        $win.Cursor = $null
    }
})

function Add-ManualRepo {
    $box = Ctl 'RepoManual'
    $t = $box.Text.Trim()
    if (-not $t) { return }
    if ($t -notmatch '^(https?://|git@|ssh://)' -and $t -notmatch '^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)?$') {
        Show-Msg "Ismeretlen formátum: $t`n`nÍrd így: tulajdonos/repo, csak a repó neve, vagy teljes git URL." 'Hibás repó'
        return
    }
    Add-RepoItem -Spec $t -Label $t -Checked $true
    $box.Text = ''
}
(Ctl 'RepoAdd').Add_Click({ try { Add-ManualRepo } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' } })
(Ctl 'RepoManual').Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq [System.Windows.Input.Key]::Return) { try { Add-ManualRepo } catch { } }
})
(Ctl 'RepoRemove').Add_Click({
    $lb = Ctl 'RepoList'
    if ($lb.SelectedIndex -ge 0) { $lb.Items.RemoveAt($lb.SelectedIndex) }
})

# ============================================================
# Pendrive
# ============================================================
# A lemez azon kötetének gyökere (pl. 'E:'), amelyen Windows telepítő van; ha nincs, $null
function Get-UsbInstallRoot([int]$DiskNumber) {
    foreach ($part in @(Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue)) {
        $dl = $part.DriveLetter
        if ($null -eq $dl -or [int][char]$dl -eq 0) { continue }
        $root = "$($dl):"
        if (Test-Path (Join-Path $root 'sources\boot.wim')) { return $root }
    }
    return $null
}
function Get-SelectedDisk {
    $item = (Ctl 'UsbList').SelectedItem
    if (-not $item -or $null -eq $item.Tag) { return $null }
    return [int]$item.Tag
}
function Update-UsbInfo {
    $info = Ctl 'UsbInfo'
    $disk = Get-SelectedDisk
    if ($null -eq $disk) { $info.Text = ''; return }
    $root = Get-UsbInstallRoot $disk
    if ($root) {
        $info.Foreground = [System.Windows.Media.Brushes]::DarkGreen
        if (Test-Path (Join-Path $root 'windows-setup\setup.ps1')) {
            $info.Text = "Ezen a pendrive-on ($root) már van Windows telepítő és személyre szabás. Egy beállítás-módosításhoz elég a 'Csak beállítások frissítése'."
        } else {
            $info.Text = "Ezen a pendrive-on ($root) van Windows telepítő, de még nincs személyre szabás. A 'Csak beállítások frissítése' ráteszi, a Windowshoz nem nyúl."
        }
    } else {
        $info.Foreground = [System.Windows.Media.Brushes]::DarkOrange
        $info.Text = 'Ezen a pendrive-on még nincs Windows telepítő: a „Teljes pendrive (Windows + beállítások)” gomb kell (ez letörli).'
    }
}
function Update-UsbList {
    $combo = Ctl 'UsbList'
    $combo.Items.Clear()
    foreach ($d in @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem })) {
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Content = ("Lemez {0}: {1} ({2} GB)" -f $d.Number, $d.FriendlyName, [math]::Round($d.Size / 1GB, 1))
        $item.Tag = [int]$d.Number
        [void]$combo.Items.Add($item)
    }
    if ($combo.Items.Count -eq 0) {
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Content = '(nincs USB-meghajtó – dugd be, és Frissítés)'
        $item.Tag = $null
        [void]$combo.Items.Add($item)
    }
    $combo.SelectedIndex = 0
    Update-UsbInfo
}
(Ctl 'UsbList').Add_SelectionChanged({ try { Update-UsbInfo } catch { } })
(Ctl 'RefreshUsb').Add_Click({ try { Update-UsbList } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' } })

# ============================================================
# Profil összeállítása, ellenőrzés, indítás
# ============================================================
function Get-UiProfile {
    $sel = @($script:AppChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
    $shortcuts = @($catalog.Shortcuts | Where-Object { $sel -contains $_.RequiresId } | ForEach-Object { [ordered]@{ Name = $_.Name; Target = $_.Target } })
    $unpin = @()
    if ((Ctl 'UnpinStore').IsChecked) { $unpin += 'Microsoft Store' }
    if ((Ctl 'UnpinEdge').IsChecked) { $unpin += 'Microsoft Edge' }
    $prodIdx = (Ctl 'OfficeProduct').SelectedIndex
    if ($prodIdx -lt 0) { $prodIdx = 0 }
    $prod = $catalog.OfficeProducts[$prodIdx]
    $custom = @(foreach ($it in (Ctl 'CustomList').Items) { if ($it.IsChecked) { [string]$it.Tag } })
    $userFolders = @()
    $ssh = (Ctl 'SshFolder').Text.Trim()
    if ($ssh) { $userFolders += $ssh }
    $wp = (Ctl 'WallpaperUrl').Text.Trim().Trim('"')   # URL vagy egy kép útja ezen a gépen
    return [ordered]@{
        AccountName     = (Ctl 'AccountName').Text.Trim()
        AccountPassword = (Ctl 'AccountPassword').Password
        WindowsIso      = (Ctl 'WindowsIso').Text.Trim()
        WingetApps      = $sel
        Shortcuts       = $shortcuts
        TaskbarUnpin    = $unpin
        WallpaperUrl    = $(if ($wp -match '^https?://') { $wp } else { '' })
        WallpaperFile   = $(if ($wp -and $wp -notmatch '^https?://') { $wp } else { '' })
        Office          = [ordered]@{
            Enabled   = [bool](Ctl 'OfficeEnabled').IsChecked
            Product   = $prod.Id
            Channel   = $prod.Channel
            Languages = @($script:LangChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
            Apps      = @($script:OfficeAppChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
        }
        Printer         = [ordered]@{ Canon = [bool](Ctl 'CanonPrinter').IsChecked }
        CustomScripts   = $custom
        UserFolders     = $userFolders
        Git             = [ordered]@{
            Name     = (Ctl 'GitName').Text.Trim()
            Email    = (Ctl 'GitEmail').Text.Trim()
            User     = (Ctl 'GitHubUser').Text.Trim()
            Method   = $(if ((Ctl 'GitHttps').IsChecked) { 'HTTPS' } else { 'SSH' })
            CloneDir = (Ctl 'GitCloneDir').Text.Trim()
            Repos    = @(foreach ($it in (Ctl 'RepoList').Items) { if ($it.IsChecked) { [string]$it.Tag } })
        }
        ComputerName     = (Ctl 'ComputerName').Text.Trim()
        Power            = [ordered]@{
            Plan      = Get-ComboTag (Ctl 'PowerPlan')
            MonitorAC = Get-IntField 'MonitorAC'
            SleepAC   = Get-IntField 'SleepAC'
            MonitorDC = Get-IntField 'MonitorDC'
            SleepDC   = Get-IntField 'SleepDC'
        }
        WindowsUpdate    = [ordered]@{
            Enabled   = [bool](Ctl 'WuEnabled').IsChecked
            AtStart   = [bool](Ctl 'WuAtStart').IsChecked
            MaxPasses = Get-IntField 'WuMaxPasses'
        }
        RefreshRate      = [ordered]@{
            Enabled = [bool](Ctl 'RefreshEnabled').IsChecked
            AC      = Get-IntField 'RefreshAC'
            DC      = Get-IntField 'RefreshDC'
        }
        Wifi             = [ordered]@{
            Ssid     = (Ctl 'WifiSsid').Text.Trim()
            Password = (Ctl 'WifiPassword').Password
            Auth     = Get-ComboTag (Ctl 'WifiAuth')
            Hidden   = [bool](Ctl 'WifiHidden').IsChecked
        }
        Tailscale        = [ordered]@{
            AuthKey    = (Ctl 'TsAuthKey').Password.Trim()
            Unattended = [bool](Ctl 'TsUnattended').IsChecked
            ExtraArgs  = (Ctl 'TsExtraArgs').Text.Trim()
        }
        VsCodeExtensions = @(foreach ($it in (Ctl 'VsList').Items) { if ($it.IsChecked) { [string]$it.Tag } })
        StartupApps      = @(foreach ($it in (Ctl 'StartupList').Items) {
            [ordered]@{ Name = [string]$it.Tag.Name; Enabled = [bool]$it.IsChecked; Location = [string]$it.Tag.Location; Command = [string]$it.Tag.Command }
        })
        Debloat          = Get-DebloatSelection
        Pins             = [ordered]@{
            TaskbarReplace = [bool](Ctl 'TaskbarReplace').IsChecked
            Items          = @(foreach ($r in (Ctl 'PinList').Items) {
                if ($r.Tag.Start.IsChecked -or $r.Tag.Taskbar.IsChecked) {
                    $pd = $r.Tag.Data
                    [ordered]@{ Name = [string]$pd.Name; Kind = [string]$pd.Kind; Link = [string]$pd.Link; AppId = [string]$pd.AppId; Start = [bool]$r.Tag.Start.IsChecked; Taskbar = [bool]$r.Tag.Taskbar.IsChecked }
                }
            })
        }
    }
}

function Test-ProfileInput($Prof, [switch]$NeedIso) {
    $acc = [string]$Prof.AccountName
    if (-not $acc) { Show-Msg 'Adj meg egy felhasználónevet (Fiók és ISO fül).' 'Hiányzik'; return $false }
    if ($acc.Length -gt 20 -or $acc -match '[\\/\[\]:;|=,+*?<>"@]') {
        Show-Msg 'A felhasználónév legfeljebb 20 karakter lehet, és nem tartalmazhatja ezeket: \ / [ ] : ; | = , + * ? < > " @' 'Hibás felhasználónév'
        return $false
    }
    if ($NeedIso -and (-not $Prof.WindowsIso -or -not (Test-Path $Prof.WindowsIso))) {
        Show-Msg 'Nincs meg a Windows ISO (Fiók és ISO fül). Tallózd be.' 'Hiányzik'
        return $false
    }
    foreach ($uf in @($Prof.UserFolders)) {
        if ($uf -and -not (Test-Path $uf)) { Show-Msg "A megadott SSH mappa nem létezik:`n$uf" 'Hiányzik'; return $false }
    }
    if ($Prof.WallpaperFile) {
        if (-not (Test-Path -LiteralPath $Prof.WallpaperFile)) { Show-Msg "A háttérkép nem található (Egyéb fül):`n$($Prof.WallpaperFile)" 'Hiányzik'; return $false }
        if ([IO.Path]::GetExtension($Prof.WallpaperFile).ToLowerInvariant() -notin @('.jpg', '.jpeg', '.png', '.bmp')) {
            Show-Msg 'A háttérkép jpg, png vagy bmp fájl lehet (Egyéb fül).' 'Hibás háttérkép'
            return $false
        }
    }
    if ($Prof.Office.Enabled -and @($Prof.Office.Languages).Count -eq 0) { Show-Msg 'Az Office-hoz válassz legalább egy nyelvet (Office fül).' 'Hiányzik'; return $false }
    # Rendszer
    $cn = [string]$Prof.ComputerName
    if ($cn -and ($cn.Length -gt 15 -or $cn -notmatch '^[A-Za-z0-9-]+$' -or $cn -match '^[0-9]+$' -or $cn.StartsWith('-') -or $cn.EndsWith('-'))) {
        Show-Msg 'A gépnév legfeljebb 15 karakter: betű, szám és kötőjel; nem lehet csak szám, és nem kezdődhet / végződhet kötőjellel (Rendszer fül).' 'Hibás gépnév'
        return $false
    }
    foreach ($k in @('MonitorAC', 'SleepAC', 'MonitorDC', 'SleepDC')) {
        $v = [int]$Prof.Power[$k]
        if ($v -lt 0 -or $v -gt 10000) { Show-Msg 'Az energiaséma időzítései egész percek legyenek, 0 = soha (Rendszer fül).' 'Hibás adat'; return $false }
    }
    $mp = [int]$Prof.WindowsUpdate.MaxPasses
    if ($mp -lt 1 -or $mp -gt 20) { Show-Msg 'A frissítési körök száma 1 és 20 között legyen (Rendszer fül).' 'Hibás adat'; return $false }
    if ($Prof.RefreshRate.Enabled) {
        foreach ($hz in @([int]$Prof.RefreshRate.AC, [int]$Prof.RefreshRate.DC)) {
            if ($hz -lt 24 -or $hz -gt 600) { Show-Msg 'A kijelző frekvenciája 24 és 600 Hz közötti egész szám legyen (Rendszer fül).' 'Hibás adat'; return $false }
        }
    }
    # Wi-Fi
    $wf = $Prof.Wifi
    if ($wf.Ssid) {
        if ([Text.Encoding]::UTF8.GetByteCount([string]$wf.Ssid) -gt 32) { Show-Msg 'A Wi-Fi hálózat neve legfeljebb 32 bájt lehet (Hálózat fül).' 'Hibás adat'; return $false }
        if ($wf.Auth -ne 'open') {
            $wp = [string]$wf.Password
            if (-not (($wp.Length -ge 8 -and $wp.Length -le 63) -or $wp -match '^[0-9A-Fa-f]{64}$')) {
                Show-Msg 'A Wi-Fi jelszó 8-63 karakter legyen (Hálózat fül). Nyílt hálózatnál válaszd a "Nyílt" biztonságot.' 'Hibás Wi-Fi jelszó'
                return $false
            }
        }
    }
    # Tailscale
    if ($Prof.Tailscale.AuthKey) {
        if (@($Prof.WingetApps) -notcontains 'Tailscale.Tailscale') {
            Show-Msg 'Az auth key-hez a Tailscale-t is be kell pipálni a Programok fülön (Segéd > Tailscale).' 'Hiányzik a Tailscale'
            return $false
        }
        if ($Prof.Tailscale.AuthKey -notmatch '^tskey-') {
            $q = 'A Tailscale auth key általában tskey- kezdetű. Biztosan jó a kulcs?'
            if ([System.Windows.MessageBox]::Show($q, 'Tailscale kulcs', 'YesNo', 'Warning') -ne 'Yes') { return $false }
        }
    }
    # VS Code
    if (@($Prof.VsCodeExtensions).Count -gt 0 -and @($Prof.WingetApps) -notcontains 'Microsoft.VisualStudioCode') {
        Show-Msg 'A VS Code bővítményekhez a VS Code-ot is be kell pipálni (Programok fül, Fejlesztés).' 'Hiányzik a VS Code'
        return $false
    }
    if ($Prof.Git.User -and $Prof.Git.User -notmatch '^[A-Za-z0-9-]+$') { Show-Msg 'Érvénytelen GitHub felhasználónév (Git és GitHub fül).' 'Hibás adat'; return $false }
    $repos = @($Prof.Git.Repos | Where-Object { $_ })
    if ($repos.Count -gt 0) {
        if (@($Prof.WingetApps) -notcontains 'Git.Git') {
            Show-Msg 'A repók klónozásához kell a Git: pipáld be a Programok fülön (Fejlesztés > Git).' 'Hiányzik a Git'
            return $false
        }
        $short = @($repos | Where-Object { $_ -notmatch '^(https?://|git@|ssh://)' -and $_ -notmatch '/' })
        if ($short.Count -gt 0 -and -not $Prof.Git.User) {
            Show-Msg "Ezekhez a repókhoz kell a GitHub felhasználónév (Git és GitHub fül): $($short -join ', ')" 'Hiányzik'
            return $false
        }
        if ($Prof.Git.Method -eq 'SSH' -and @($Prof.UserFolders).Count -eq 0) {
            $q = 'SSH-val klónoznál, de nem adtál meg .ssh mappát (Egyéb fül), így kulcs nélkül a klónozás nem fog sikerülni. Mégis folytatod?'
            if ([System.Windows.MessageBox]::Show($q, 'Nincs SSH kulcs', 'YesNo', 'Warning') -ne 'Yes') { return $false }
        }
    }
    return $true
}

function Get-OfficeText($Prof) {
    if (-not $Prof.Office.Enabled) { return 'nincs' }
    return [string](($catalog.OfficeProducts | Where-Object { $_.Id -eq $Prof.Office.Product } | Select-Object -First 1).Name)
}

function Get-ProfileSummary($Prof) {
    $cn = if ($Prof.ComputerName) { $Prof.ComputerName } else { 'véletlen' }
    $wifi = if ($Prof.Wifi.Ssid) { $Prof.Wifi.Ssid } else { 'nincs' }
    $ts = if ($Prof.Tailscale.AuthKey) { 'automatikus csatlakozás' } else { 'kézi' }
    $plan = Get-ComboTag (Ctl 'PowerPlan')
    if (-not $plan) { $plan = 'nem változik' }
    return "$(@($Prof.WingetApps).Count) program, Office: $(Get-OfficeText $Prof).`nGépnév: $cn, Wi-Fi: $wifi, Tailscale: $ts, energiaséma: $plan."
}

function Start-Builder([string]$Mode, $Prof, [int]$DiskNum) {
    $profilePath = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-profile-' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($profilePath, ($Prof | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
    $builder = Join-Path $PSScriptRoot 'New-WinSetupUsb.ps1'
    $psArgs = @('-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$builder`"", '-ProfilePath', "`"$profilePath`"", '-Mode', $Mode)
    if ($Mode -ne 'TestIso') { $psArgs += @('-DiskNumber', $DiskNum) }
    if ($Mode -eq 'PersonalizationOnly') { $psArgs += '-Force' }   # a GUI már megerősítette; a Windowshoz nem nyúl
    Start-Process powershell.exe -ArgumentList $psArgs -Verb RunAs
}

(Ctl 'BuildFull').Add_Click({
    try {
        $prof = Get-UiProfile
        if (-not (Test-ProfileInput $prof -NeedIso)) { return }
        $disk = Get-SelectedDisk
        if ($null -eq $disk) { Show-Msg 'Válassz USB-meghajtót (Pendrive fül).' 'Hiányzik'; return }
        $msg = "Biztosan elkészítsem a TELJES pendrive-ot?`n`nA(z) $disk. lemez MINDEN adata törlődik, és rákerül a Windows + a beállítások.`n" +
               "$(Get-ProfileSummary $prof)`n`nA pendrive sebességétől függően 10-50 perc."
        if ([System.Windows.MessageBox]::Show($msg, 'Megerősítés', 'YesNo', 'Warning') -ne 'Yes') { return }
        Save-UiState $prof
        Start-Builder -Mode 'Full' -Prof $prof -DiskNum $disk
        (Ctl 'Status').Text = 'A teljes pendrive készítése külön ablakban fut (a törlés előtt ott még be kell írni: IGEN).'
    } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' }
})

(Ctl 'BuildTest').Add_Click({
    try {
        $prof = Get-UiProfile
        if (-not (Test-ProfileInput $prof -NeedIso)) { return }
        $msg = "Elindítsam a tesztet Hyper-V-ben ezekkel a beállításokkal? Pendrive nem kell.`n`n" +
               "A WinSetup-test VM lemeze üres állapotra áll vissza (ha már van ilyen VM), és a telepítés elölről indul.`n`n$(Get-ProfileSummary $prof)"
        if ($prof.Tailscale.AuthKey) {
            $msg += "`n`nFigyelem: a teszt VM is csatlakozik a tailnetedhez ezzel a kulccsal (utána töröld az admin konzolban, vagy használj ephemeral kulcsot)."
        }
        if ([System.Windows.MessageBox]::Show($msg, 'Hyper-V teszt', 'YesNo', 'Question') -ne 'Yes') { return }
        Save-UiState $prof
        Start-Builder -Mode 'TestIso' -Prof $prof -DiskNum -1
        (Ctl 'Status').Text = 'A teszt külön ablakban indul. A VM ablakában a "Press any key to boot from CD or DVD" feliratnál nyomj meg egy billentyűt.'
    } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' }
})

(Ctl 'BuildPers').Add_Click({
    try {
        $prof = Get-UiProfile
        if (-not (Test-ProfileInput $prof)) { return }
        $disk = Get-SelectedDisk
        if ($null -eq $disk) { Show-Msg 'Válassz USB-meghajtót (Pendrive fül).' 'Hiányzik'; return }
        $root = Get-UsbInstallRoot $disk
        if (-not $root) {
            Show-Msg 'Ezen a pendrive-on még nincs Windows telepítő. Előbb a „Teljes pendrive (Windows + beállítások)” gombbal készítsd el.' 'Nincs Windows a pendrive-on'
            return
        }
        $msg = "Frissítsem a beállításokat a(z) $root pendrive-on?`n`nA Windows NEM változik: csak az autounattend.xml és a windows-setup mappa cserélődik " +
               "(a pendrive-on kézzel végzett módosítások elvesznek).`n`n$(Get-ProfileSummary $prof)"
        if ([System.Windows.MessageBox]::Show($msg, 'Megerősítés', 'YesNo', 'Question') -ne 'Yes') { return }
        Save-UiState $prof
        Start-Builder -Mode 'PersonalizationOnly' -Prof $prof -DiskNum $disk
        (Ctl 'Status').Text = 'A beállítások frissítése külön ablakban fut (pár másodperc).'
    } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' }
})

(Ctl 'ResetBtn').Add_Click({
    try {
        $q = 'Visszaállítsam az alapértékeket? Az elmentett beállításaid (pipák, Office, sorrend, jelszavak) törlődnek.'
        if ([System.Windows.MessageBox]::Show($q, 'Alapértékek', 'YesNo', 'Question') -ne 'Yes') { return }
        Remove-Item -LiteralPath $statePath -Force -ErrorAction SilentlyContinue
        Set-UiState $null
        (Ctl 'ScanStatus').Text = ''
        (Ctl 'Status').Text = 'Alapértékek visszaállítva.'
    } catch { Show-Msg "Hiba: $($_.Exception.Message)" 'Hiba' }
})

# ============================================================
# Indulás: az előző beállítások betöltése
# ============================================================
$last = $null
if (Test-Path $statePath) {
    try { $last = [IO.File]::ReadAllText($statePath, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $last = $null }
}
try { Update-PinChoices } catch { }
Set-UiState $last
if ($last) { (Ctl 'Status').Text = 'Az előző beállításaid betöltve.' }
Update-UsbList

# Bezáráskor is megjegyzi a beállításokat (a jelszavakat csak titkosítva, ha engedted)
$win.Add_Closing({ try { Save-UiState (Get-UiProfile) } catch { } })

[void]$win.ShowDialog()
