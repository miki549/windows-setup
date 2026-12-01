<#
.SYNOPSIS
    Laptop: a kijelző frissítési frekvenciáját az áramforráshoz igazítja
    (töltőről pl. 144 Hz, akkuról pl. 60 Hz).

.DESCRIPTION
    A WinSetup "WinSetup-RefreshRate" ütemezett feladata futtatja a bejelentkezett felhasználó
    nevében: bejelentkezéskor, a töltő be- vagy kihúzásakor (Kernel-Power 105), alvásból
    ébredéskor (Power-Troubleshooter 1) és Modern Standby-ból ébredéskor (Kernel-Power 507).

    - Az elsődleges kijelzőt állítja, a mostani felbontáson.
    - Csak akkor vált, ha a mostani érték más, és a kijelző tudja a cél frekvenciát.
    - A váltás nem kerül a registrybe: egy újraindítás a Windowsban mentett értékre állít vissza,
      amit a feladat a következő bejelentkezéskor újra a helyesre javít.
    - Akkumulátor nélküli gépen (asztali gép) nem csinál semmit.
    - Napló: %LOCALAPPDATA%\WinSetup\refresh-rate.log

    Kézi futtatás:
        powershell -ExecutionPolicy Bypass -File Set-RefreshRate.ps1 -AcHz 144 -DcHz 60 -DelaySeconds 0
#>
[CmdletBinding()]
param(
    [int]$AcHz = 144,
    [int]$DcHz = 60,
    [int]$DelaySeconds = 3
)

$ErrorActionPreference = 'Stop'
$logDir = Join-Path $env:LOCALAPPDATA 'WinSetup'
$logFile = Join-Path $logDir 'refresh-rate.log'

function Write-RateLog([string]$Message) {
    try {
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        Add-Content -Path $logFile -Value ('{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8
        $lines = @(Get-Content -Path $logFile -ErrorAction SilentlyContinue)
        if ($lines.Count -gt 300) { Set-Content -Path $logFile -Value ($lines | Select-Object -Last 200) -Encoding UTF8 }
    } catch { }
}

try {
    # Ébredés vagy töltőcsere után a kijelzőnek és az áramforrás-állapotnak kell egy kis idő
    if ($DelaySeconds -gt 0) { Start-Sleep -Seconds $DelaySeconds }

    Add-Type -AssemblyName System.Windows.Forms
    $power = [System.Windows.Forms.SystemInformation]::PowerStatus
    if (([int]$power.BatteryChargeStatus -band 128) -ne 0) {   # 128 = NoSystemBattery
        Write-RateLog 'Nincs akkumulator a gepben, nem valtoztatok.'
        return
    }
    $onAc = ($power.PowerLineStatus -eq [System.Windows.Forms.PowerLineStatus]::Online)
    $target = if ($onAc) { $AcHz } else { $DcHz }
    $source = if ($onAc) { 'halozat' } else { 'akkumulator' }

    if (-not ('WinSetupDisplay' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class WinSetupDisplay {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion;
        public short dmDriverVersion;
        public short dmSize;
        public short dmDriverExtra;
        public int dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public int dmDisplayOrientation;
        public int dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel;
        public int dmPelsWidth;
        public int dmPelsHeight;
        public int dmDisplayFlags;
        public int dmDisplayFrequency;
        public int dmICMMethod;
        public int dmICMIntent;
        public int dmMediaType;
        public int dmDitherType;
        public int dmReserved1;
        public int dmReserved2;
        public int dmPanningWidth;
        public int dmPanningHeight;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern bool EnumDisplaySettings(string deviceName, int modeNum, ref DEVMODE devMode);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int ChangeDisplaySettingsEx(string deviceName, ref DEVMODE devMode, IntPtr hwnd, int flags, IntPtr lParam);
    public static DEVMODE NewMode() {
        DEVMODE d = new DEVMODE();
        d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
        return d;
    }
}
'@
    }

    # A mostani mód (elsődleges kijelző)
    $current = [WinSetupDisplay]::NewMode()
    if (-not [WinSetupDisplay]::EnumDisplaySettings($null, -1, [ref]$current)) { throw 'Nem tudom lekerdezni a kijelzo mostani modjat.' }
    $now = $current.dmDisplayFrequency
    if ($now -eq $target) {
        Write-RateLog ("{0}: mar {1} Hz, nincs teendo" -f $source, $now)
        return
    }

    # Tudja-e a kijelző a cél frekvenciát a mostani felbontáson?
    $supported = $false
    $i = 0
    $mode = [WinSetupDisplay]::NewMode()
    while ([WinSetupDisplay]::EnumDisplaySettings($null, $i, [ref]$mode)) {
        if ($mode.dmPelsWidth -eq $current.dmPelsWidth -and $mode.dmPelsHeight -eq $current.dmPelsHeight -and $mode.dmDisplayFrequency -eq $target) {
            $supported = $true
            break
        }
        $i++
    }
    if (-not $supported) {
        Write-RateLog ("{0}: a kijelzo nem tud {1} Hz-et {2}x{3} felbontason, marad {4} Hz" -f $source, $target, $current.dmPelsWidth, $current.dmPelsHeight, $now)
        return
    }

    $current.dmDisplayFrequency = $target
    $current.dmFields = 0x400000   # DM_DISPLAYFREQUENCY
    $result = [WinSetupDisplay]::ChangeDisplaySettingsEx($null, [ref]$current, [IntPtr]::Zero, 0, [IntPtr]::Zero)
    if ($result -eq 0) {
        Write-RateLog ("{0}: {1} Hz -> {2} Hz" -f $source, $now, $target)
    } else {
        Write-RateLog ("{0}: a valtas {1} Hz-re nem sikerult (kod: {2})" -f $source, $target, $result)
    }
} catch {
    Write-RateLog ("HIBA: {0}" -f $_.Exception.Message)
}
