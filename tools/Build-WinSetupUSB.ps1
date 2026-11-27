<#
.SYNOPSIS
    WinSetup – grafikus konfigurátor. Kipipálod, mi legyen a gépen, és elkészíti a
    bootolható, személyre szabott Windows 11 telepítő pendrive-ot.

.DESCRIPTION
    Nem kell scriptet szerkesztened: egy ablakban kiválasztod a programokat, az Office
    verziót/nyelvet, a fiókot, és a cél pendrive-ot. A "Pendrive készítése" gomb legenerálja
    a beállításokat, és meghívja a tools\New-WinSetupUsb.ps1-et, ami elkészíti a pendrive-ot.

    Rendszergazdaként futtasd (a pendrive formázásához kell):
        powershell -ExecutionPolicy Bypass -File .\tools\Build-WinSetupUSB.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$RepoRoot = Split-Path -Parent $PSScriptRoot
$catalogPath = Join-Path $RepoRoot 'config\catalog.psd1'
if (-not (Test-Path $catalogPath)) { throw "Nincs meg a katalogus: $catalogPath" }
$catalog = Import-PowerShellDataFile -Path $catalogPath

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="WinSetup – pendrive készítő" Height="640" Width="720" WindowStartupLocation="CenterScreen">
  <Grid Margin="10">
    <Grid.RowDefinitions>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>
    <TabControl Grid.Row="0" x:Name="Tabs">
      <TabItem Header="Programok">
        <ScrollViewer VerticalScrollBarVisibility="Auto">
          <StackPanel x:Name="AppsPanel" Margin="8"/>
        </ScrollViewer>
      </TabItem>
      <TabItem Header="Office">
        <StackPanel Margin="12">
          <CheckBox x:Name="OfficeEnabled" Content="Office telepítése" IsChecked="True" FontWeight="Bold" Margin="0,0,0,10"/>
          <TextBlock Text="Verzió:" Margin="0,4,0,2"/>
          <ComboBox x:Name="OfficeProduct" Width="420" HorizontalAlignment="Left"/>
          <TextBlock Text="Nyelvek:" Margin="0,12,0,2"/>
          <StackPanel x:Name="OfficeLangs" Orientation="Horizontal"/>
          <TextBlock Text="Appok:" Margin="0,12,0,2"/>
          <WrapPanel x:Name="OfficeApps"/>
        </StackPanel>
      </TabItem>
      <TabItem Header="Egyéb">
        <StackPanel Margin="12">
          <CheckBox x:Name="CanonPrinter" Content="Canon TS3351 nyomtató telepítése (a végén, kézi kattintással)" IsChecked="True" Margin="0,0,0,10"/>
          <CheckBox x:Name="UnpinStore" Content="Microsoft Store levétele a tálcáról" IsChecked="True" Margin="0,0,0,6"/>
          <CheckBox x:Name="UnpinEdge" Content="Microsoft Edge levétele a tálcáról" IsChecked="True" Margin="0,0,0,10"/>
          <TextBlock Text="Háttérkép URL (üres = alapértelmezett):" Margin="0,4,0,2"/>
          <TextBox x:Name="WallpaperUrl" Width="480" HorizontalAlignment="Left"/>
          <TextBlock Text="SSH mappa (.ssh) – a friss gép felhasználói mappájába kerül (üres = nem másol):" Margin="0,16,0,2"/>
          <StackPanel Orientation="Horizontal">
            <TextBox x:Name="SshFolder" Width="480"/>
            <Button x:Name="BrowseSsh" Content="Tallózás…" Width="90" Margin="8,0,0,0"/>
          </StackPanel>
          <TextBlock TextWrapping="Wrap" Foreground="#888" Margin="0,4,0,0"
            Text="A kulcsok a pendrive-ra kerülnek; kezeld a pendrive-ot bizalmasan. A repóba semmi nem kerül belőle."/>
        </StackPanel>
      </TabItem>
      <TabItem Header="Saját scriptek">
        <Grid Margin="12">
          <Grid.ColumnDefinitions>
            <ColumnDefinition Width="*"/>
            <ColumnDefinition Width="Auto"/>
          </Grid.ColumnDefinitions>
          <StackPanel Grid.Column="0">
            <TextBlock TextWrapping="Wrap" Margin="0,0,0,6"
              Text="A custom mappa .ps1 scriptjei. Pipáld ki, melyik fusson, és a jobb oldali gombokkal állítsd a sorrendet (felülről lefelé fut). A programok, a nyomtató és az Office után, az újraindítás előtt futnak."/>
            <ListBox x:Name="CustomList" Height="340"/>
            <TextBlock x:Name="CustomEmpty" Foreground="#888" Margin="0,6,0,0"
              Text="(nincs .ps1 a custom mappában – tegyél bele egyet, és indítsd újra a konfigurátort)"/>
          </StackPanel>
          <StackPanel Grid.Column="1" Margin="10,28,0,0">
            <Button x:Name="CustomUp" Content="Fel" Width="80" Margin="0,0,0,6"/>
            <Button x:Name="CustomDown" Content="Le" Width="80"/>
          </StackPanel>
        </Grid>
      </TabItem>
      <TabItem Header="Fiók és ISO">
        <StackPanel Margin="12">
          <TextBlock Text="Felhasználónév (helyi rendszergazda):" Margin="0,4,0,2"/>
          <TextBox x:Name="AccountName" Width="300" HorizontalAlignment="Left" Text="Miki"/>
          <TextBlock Text="Jelszó (üres = nincs jelszó, automatikus bejelentkezés):" Margin="0,12,0,2"/>
          <PasswordBox x:Name="AccountPassword" Width="300" HorizontalAlignment="Left"/>
          <TextBlock Text="Windows 11 ISO:" Margin="0,16,0,2"/>
          <StackPanel Orientation="Horizontal">
            <TextBox x:Name="WindowsIso" Width="520"/>
            <Button x:Name="BrowseIso" Content="Tallózás…" Width="90" Margin="8,0,0,0"/>
          </StackPanel>
        </StackPanel>
      </TabItem>
      <TabItem Header="Pendrive">
        <StackPanel Margin="12">
          <TextBlock TextWrapping="Wrap" Foreground="#B00020" Margin="0,0,0,10"
                     Text="FIGYELEM: a kiválasztott pendrive MINDEN adata törlődik. Csak USB-meghajtók jelennek meg."/>
          <StackPanel Orientation="Horizontal">
            <ComboBox x:Name="UsbList" Width="480"/>
            <Button x:Name="RefreshUsb" Content="Frissítés" Width="90" Margin="8,0,0,0"/>
          </StackPanel>
        </StackPanel>
      </TabItem>
    </TabControl>
    <StackPanel Grid.Row="1" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,10,0,0">
      <TextBlock x:Name="Status" VerticalAlignment="Center" Margin="0,0,12,0" Foreground="#444"/>
      <Button x:Name="BuildBtn" Content="Pendrive készítése" Width="170" Height="32" FontWeight="Bold"/>
    </StackPanel>
  </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$win = [Windows.Markup.XamlReader]::Load($reader)
function Ctl([string]$n) { return $win.FindName($n) }

# --- Programok feltöltése (kategóriánként) ----------------------------------
$script:AppChecks = @()
$appsPanel = Ctl 'AppsPanel'
foreach ($cat in ($catalog.Apps | ForEach-Object { $_.Category } | Select-Object -Unique)) {
    $hdr = New-Object System.Windows.Controls.TextBlock
    $hdr.Text = $cat; $hdr.FontWeight = 'Bold'; $hdr.Margin = '0,8,0,2'
    [void]$appsPanel.Children.Add($hdr)
    $wrap = New-Object System.Windows.Controls.WrapPanel
    foreach ($app in ($catalog.Apps | Where-Object { $_.Category -eq $cat })) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Content = $app.Name; $cb.Tag = $app.Id; $cb.IsChecked = [bool]$app.Default
        $cb.Width = 220; $cb.Margin = '2,3,2,3'
        [void]$wrap.Children.Add($cb)
        $script:AppChecks += $cb
    }
    [void]$appsPanel.Children.Add($wrap)
}

# --- Office ------------------------------------------------------------------
$prodCombo = Ctl 'OfficeProduct'
foreach ($pr in $catalog.OfficeProducts) { [void]$prodCombo.Items.Add($pr.Name) }
$defProd = ($catalog.OfficeProducts | Where-Object { $_.Default } | Select-Object -First 1)
if ($defProd) { $prodCombo.SelectedIndex = [array]::IndexOf(($catalog.OfficeProducts | ForEach-Object { $_.Name }), $defProd.Name) }
else { $prodCombo.SelectedIndex = 0 }

$script:LangChecks = @()
$langPanel = Ctl 'OfficeLangs'
foreach ($lng in $catalog.OfficeLanguages) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $lng.Name; $cb.Tag = $lng.Id; $cb.IsChecked = [bool]$lng.Default; $cb.Margin = '0,0,14,0'
    [void]$langPanel.Children.Add($cb); $script:LangChecks += $cb
}
$script:OfficeAppChecks = @()
$oappPanel = Ctl 'OfficeApps'
foreach ($oa in $catalog.OfficeApps) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $oa.Name; $cb.Tag = $oa.Id; $cb.IsChecked = [bool]$oa.Default; $cb.Width = 120; $cb.Margin = '2,3,2,3'
    [void]$oappPanel.Children.Add($cb); $script:OfficeAppChecks += $cb
}

# --- Saját scriptek listája (custom\*.ps1) ----------------------------------
$customList = Ctl 'CustomList'
$customFiles = @(Get-ChildItem -Path (Join-Path $RepoRoot 'custom') -Filter '*.ps1' -File -ErrorAction SilentlyContinue | Sort-Object Name)
foreach ($f in $customFiles) {
    $cb = New-Object System.Windows.Controls.CheckBox
    $cb.Content = $f.Name; $cb.Tag = $f.Name; $cb.IsChecked = $true
    [void]$customList.Items.Add($cb)
}
if ($customFiles.Count -gt 0) { (Ctl 'CustomEmpty').Visibility = 'Collapsed' }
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

# --- Windows ISO automatikus megtalálása -------------------------------------
$downloads = Join-Path $env:USERPROFILE 'Downloads'
try { $downloads = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path } catch { }
$iso = Get-ChildItem -Path $downloads -Filter 'Win11*.iso' -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($iso) { (Ctl 'WindowsIso').Text = $iso.FullName }

(Ctl 'BrowseIso').Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'ISO fájl (*.iso)|*.iso'
    if ($dlg.ShowDialog() -eq 'OK') { (Ctl 'WindowsIso').Text = $dlg.FileName }
})

# SSH mappa: alapból a saját .ssh, ha van
$defSsh = Join-Path $env:USERPROFILE '.ssh'
if (Test-Path $defSsh) { (Ctl 'SshFolder').Text = $defSsh }
(Ctl 'BrowseSsh').Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = 'Válaszd ki az .ssh mappát'
    $cur = (Ctl 'SshFolder').Text
    if ($cur -and (Test-Path $cur)) { $dlg.SelectedPath = $cur }
    if ($dlg.ShowDialog() -eq 'OK') { (Ctl 'SshFolder').Text = $dlg.SelectedPath }
})

# --- USB-meghajtók listája ---------------------------------------------------
function Update-UsbList {
    $combo = Ctl 'UsbList'; $combo.Items.Clear()
    $disks = Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem }
    foreach ($d in $disks) {
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Content = ("Lemez {0}: {1} ({2} GB)" -f $d.Number, $d.FriendlyName, [math]::Round($d.Size / 1GB, 1))
        $item.Tag = $d.Number
        [void]$combo.Items.Add($item)
    }
    if ($combo.Items.Count -gt 0) { $combo.SelectedIndex = 0 }
    else {
        $item = New-Object System.Windows.Controls.ComboBoxItem
        $item.Content = '(nincs USB-meghajtó – dugd be, és Frissítés)'; $item.Tag = $null
        [void]$combo.Items.Add($item); $combo.SelectedIndex = 0
    }
}
(Ctl 'RefreshUsb').Add_Click({ Update-UsbList })
Update-UsbList

# --- Build -------------------------------------------------------------------
(Ctl 'BuildBtn').Add_Click({
    $status = Ctl 'Status'
    try {
        $account = (Ctl 'AccountName').Text.Trim()
        if (-not $account) { [System.Windows.MessageBox]::Show('Adj meg egy felhasználónevet.', 'Hiányzik'); return }
        $isoPath = (Ctl 'WindowsIso').Text.Trim()
        if (-not $isoPath -or -not (Test-Path $isoPath)) { [System.Windows.MessageBox]::Show('Nincs meg a Windows ISO. Tallózd be.', 'Hiányzik'); return }
        $usbItem = (Ctl 'UsbList').SelectedItem
        if (-not $usbItem -or -not $usbItem.Tag) { [System.Windows.MessageBox]::Show('Válassz USB-meghajtót.', 'Hiányzik'); return }
        $diskNum = [int]$usbItem.Tag

        $selApps = @($script:AppChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
        $selIds = $selApps
        $shortcuts = @($catalog.Shortcuts | Where-Object { $selIds -contains $_.RequiresId } | ForEach-Object { @{ Name = $_.Name; Target = $_.Target } })
        $unpin = @()
        if ((Ctl 'UnpinStore').IsChecked) { $unpin += 'Microsoft Store' }
        if ((Ctl 'UnpinEdge').IsChecked) { $unpin += 'Microsoft Edge' }
        $prodIdx = (Ctl 'OfficeProduct').SelectedIndex; if ($prodIdx -lt 0) { $prodIdx = 0 }
        $prod = $catalog.OfficeProducts[$prodIdx]
        $customSelected = @()
        foreach ($it in (Ctl 'CustomList').Items) { if ($it.IsChecked) { $customSelected += [string]$it.Tag } }
        $userFolders = @()
        $sshPath = (Ctl 'SshFolder').Text.Trim()
        if ($sshPath) {
            if (-not (Test-Path $sshPath)) { [System.Windows.MessageBox]::Show('A megadott SSH mappa nem létezik.', 'Hiányzik'); return }
            $userFolders += $sshPath
        }
        $prof = [ordered]@{
            AccountName     = $account
            AccountPassword = (Ctl 'AccountPassword').Password
            WindowsIso      = $isoPath
            WingetApps      = $selApps
            Shortcuts       = $shortcuts
            TaskbarUnpin    = $unpin
            WallpaperUrl    = (Ctl 'WallpaperUrl').Text.Trim()
            Office          = [ordered]@{
                Enabled   = [bool](Ctl 'OfficeEnabled').IsChecked
                Product   = $prod.Id
                Channel   = $prod.Channel
                Languages = @($script:LangChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
                Apps      = @($script:OfficeAppChecks | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
            }
            Printer         = [ordered]@{ Canon = [bool](Ctl 'CanonPrinter').IsChecked }
            CustomScripts   = $customSelected
            UserFolders     = $userFolders
        }

        $msg = "Biztosan elkészítsem a pendrive-ot?`n`nA(z) $diskNum. lemez MINDEN adata törlődik.`n$($selApps.Count) program, Office: $($prod.Name)."
        if ([System.Windows.MessageBox]::Show($msg, 'Megerősítés', 'YesNo', 'Warning') -ne 'Yes') { return }

        $profPath = Join-Path ([IO.Path]::GetTempPath()) ('winsetup-profile-' + [guid]::NewGuid().ToString('N') + '.json')
        ($prof | ConvertTo-Json -Depth 6) | Set-Content -Path $profPath -Encoding UTF8
        $builder = Join-Path $PSScriptRoot 'New-WinSetupUsb.ps1'
        $psArgs = @('-NoExit', '-ExecutionPolicy', 'Bypass', '-File', "`"$builder`"", '-ProfilePath', "`"$profPath`"", '-DiskNumber', $diskNum)
        Start-Process powershell.exe -ArgumentList $psArgs -Verb RunAs
        $status.Text = 'A pendrive készítése külön ablakban fut…'
    } catch {
        [System.Windows.MessageBox]::Show("Hiba: $($_.Exception.Message)", 'Hiba')
    }
})

[void]$win.ShowDialog()
