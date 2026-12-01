# ============================================================
# A gép személyre szabása – EZT a fájlt szerkeszd, a setup.ps1-hez
# elvileg nem kell hozzányúlni.
# Az utakban használhatsz környezeti változókat: %ProgramData%, %USERPROFILE%,
# %LOCALAPPDATA%, %ProgramFiles% stb.
# Tömbökben – @( ... ) – az elemeket vesszővel válaszd el.
# ============================================================
@{
    # Munkakönyvtár: letöltések, állapot (state.json), napló
    WorkDir      = '%ProgramData%\WinSetup'

    # Rendszer-visszaállítási pont a legelején
    RestorePoint = $true

    WindowsUpdate = @{
        Enabled   = $true
        # $true: egy frissítési kör a setup ELEJÉN (friss gépen akár 40 perc, mielőtt bármi települne).
        # $false: a frissítés csak a setup utáni újraindítástól fut, a háttérben.
        AtStart   = $false
        # A setup végén egy SYSTEM-ként futó ütemezett feladat jön létre, ami minden
        # indításkor keres, telepít, szükség esetén újraindít – amíg van frissítés,
        # de legfeljebb ennyiszer:
        MaxPasses = 5
    }

    # Win11Debloat – RÖGZÍTETT verzióval. Új verzióra váltás előtt futtasd:
    #   tools\Test-DebloatConfig.ps1 -Tag latest
    # Ez kiírja az új Tag + Sha256 értéket és ellenőrzi a configot.
    Debloat = @{
        Enabled = $true
        Tag     = '2026.10.30'
        Sha256  = '6830BF501D2740C3317133AC0ECDC2A3AB80ED7F6C83E7F0F20DC66AFBF758A7'
        Config  = 'config\debloat.json'     # a repó gyökeréhez képest
    }

    Wallpaper = @{
        # TIPP: töltsd fel a képet a saját GitHub release-edbe, és azt az URL-t írd ide
        Url  = 'https://wallpapercave.com/wp/zEKwfny.jpg'
        # Kép a pendrive-ról (a repón belüli út, pl. 'config\wallpaper.jpg'). Ha meg van adva, ez nyer
        # az URL-lel szemben. A konfigurátor tölti ki, amikor a gépedről tallózol képet.
        File = ''
        Path = '%USERPROFILE%\Pictures\wallpaper.jpg'
    }

    # Ezeket az ikonokat leveszi a tálcáról (a Win11Debloat után). A Start menüben
    # látható nevük kell, pontosan (pl. 'Microsoft Store', 'Microsoft Edge').
    TaskbarUnpin = @('Microsoft Store', 'Microsoft Edge')

    # winget csomagok (pontos ID-k: winget search <név>). Sorrendben települnek.
    WingetApps = @(
        'RevoUninstaller.RevoUninstaller',
        'RARLab.WinRAR',
        'Notepad++.Notepad++',
        'Google.Chrome',
        'Google.GoogleDrive',
        'OpenWhisperSystems.Signal',
        'Valve.Steam',
        'Git.Git',
        'Discord.Discord',
        'Vendicated.Vencord',          # a Discord után legyen
        'Oracle.VirtualBox',
        'JetBrains.Toolbox',
        'WinSCP.WinSCP',
        'HandBrake.HandBrake',
        'ByteDance.CapCut',
        'ch.LosslessCut',
        'Bitwarden.Bitwarden',
        'Microsoft.VisualStudioCode',
        'GIMP.GIMP',
        'AnyDesk.AnyDesk'
    )

    # Asztali parancsikonok (csak akkor jön létre, ha a cél létezik)
    Shortcuts = @(
        @{ Name = 'LosslessCut'; Target = '%LOCALAPPDATA%\Microsoft\WinGet\Packages\ch.LosslessCut_Microsoft.Winget.Source_8wekyb3d8bbwe\LosslessCut.exe' },
        @{ Name = 'HandBrake';   Target = '%ProgramFiles%\HandBrake\HandBrake.exe' }
    )

    # NVIDIA app – nincs wingeten. A hivatalos oldalról olvassa ki az aktuális
    # x64 telepítő linkjét; ha nem sikerül, a FallbackUrl-ről tölt.
    # A tartalékot verziószám NÉLKÜLI néven tárold, akkor a configon sem kell változtatni.
    NvidiaApp = @{
        Enabled         = $true
        OnlyIfNvidiaGpu = $true
        PageUrl         = 'https://www.nvidia.com/en-us/software/nvidia-app/'
        FallbackUrl     = 'https://github.com/miki549/setup-files/releases/download/v1.0/NVIDIA_app.exe'
        SilentArgs      = '-s'
    }

    # Egyéb telepítők, amik nincsenek wingeten (Url + csendes kapcsolók)
    Installers = @(
        @{
            Name       = 'XPPen'
            Url        = 'https://github.com/miki549/setup-files/releases/download/v1.0/XPPen.exe'
            # A telepítő Inno Setup 6.3-mal készült (ellenőrizve), ezek a csendes kapcsolói:
            SilentArgs = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-'
            # Ha a driver telepítésekor feljön a "Telepíti ezt az eszközszoftvert?" kérdés,
            # tedd fel a kiadó tanúsítványát (.cer) és add meg itt (lásd README):
            TrustCertUrl = ''
        }
    )

    # Nyomtatók csendes telepítése egy kicsomagolt driverből (.inf zip) – lásd README.
    # A Canon most kézi telepítőként megy (ManualInstallers), így ez üres.
    Printers = @()

    # Office: az Office Deployment Tool-t (setup.exe) közvetlenül a Microsoft CDN-jéről
    # tölti le (aláírás-ellenőrzéssel), és a config\office.xml alapján telepít.
    # Nem függ a wingettől.
    Office = @{
        Enabled = $true
        Config  = 'config\office.xml'
        OdtUrl  = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'
    }

    # Energiaséma és időzítések – a setup pontosan ezt alkalmazza (a konfigurátorban gépenként állítod).
    # Plan: 'UltimatePerformance' | 'HighPerformance' | 'Balanced' | '' (ne nyúljon hozzá)
    # Percben, 0 = soha. AC = hálózatról, DC = akkumulátorról (asztali gépen a DC hatástalan).
    Power = @{
        Plan      = 'UltimatePerformance'
        MonitorAC = 0
        SleepAC   = 0
        MonitorDC = 10
        SleepDC   = 30
    }

    # Laptop: a kijelző frissítési frekvenciája az áramforrás szerint (Hz). Bekapcsolva egy ütemezett
    # feladat bejelentkezéskor, a töltő be-/kihúzásakor és ébredéskor átállítja az elsődleges kijelzőt.
    # Akku nélküli gépen nem csinál semmit; ha a kijelző nem tudja a megadott értéket, nem vált.
    RefreshRate = @{
        Enabled = $false
        AC      = 144
        DC      = 60
    }

    # A custom\ mappában lévő saját .ps1 scriptek futtatása.
    # Order: ha megadod, CSAK a felsorolt scriptek futnak, EBBEN a sorrendben (a grafikus
    # konfigurátor ezt állítja). Ha nincs Order, minden .ps1 fut, fájlnév szerinti sorrendben.
    CustomScripts = @{
        Enabled = $true
        Dir     = 'custom'
        # Order = @('10-elso.ps1', '20-masodik.ps1')
    }

    # Fájlok, amiket a friss gép felhasználói mappájába (%USERPROFILE%) másol (pl. .ssh).
    # A grafikus konfigurátor tölti fel a userfiles\ mappát; kézzel is tehetsz bele dolgokat.
    # A .ssh jogosultságait a setup automatikusan szigorítja (az OpenSSH megköveteli).
    UserFiles = @{
        Enabled = $true
        Dir     = 'userfiles'
    }

    # Git és GitHub: a programok és a .ssh után beállítja a git felhasználót, és klónozza a repókat.
    # Repos: teljes git URL-ek (SSH: git@github.com:tulajdonos/repo.git – a .ssh kulcsokkal, privát
    # repókhoz is; HTTPS: https://github.com/tulajdonos/repo.git – csak publikus repók).
    # Jelszavas SSH kulccsal a klónozás nem fut le (nem akad meg, hanem hibát jelez).
    # A grafikus konfigurátor "Git és GitHub" füle tölti ki.
    Git = @{
        Name     = ''
        Email    = ''
        CloneDir = '%USERPROFILE%\repositories'
        Repos    = @()
    }

    # VS Code bővítmények (azonosító: kiado.nev, pl. 'ms-python.python'), a VS Code telepítése után.
    VsCodeExtensions = @()

    # Tailscale: a telepítése után automatikus csatlakozás a tailnetedhez.
    # Az auth key NEM itt van: a konfigurátor a config\tailscale-authkey.txt fájlba írja,
    # amit a setup sikeres használat után töröl a gépről (a pendrive-on megmarad).
    Tailscale = @{
        Enabled    = $false
        Unattended = $true      # bejelentkezés nélkül is kapcsolódjon (Windows "unattended" mód)
        ExtraArgs  = ''         # további 'tailscale up' kapcsolók, pl. '--accept-routes'
    }

    # Indítópult: mely programok induljanak a géppel (mint a Feladatkezelő "Indítás" lapja).
    # Name     = a Run bejegyzés neve, vagy az Indítópult mappabeli parancsikon fájlneve
    # Enabled  = $true: induljon, $false: ne induljon
    # Location = 'Run' (mindegyik Run kulcs) | 'HKCU' | 'HKLM' | 'HKLM32' | 'StartupUser' | 'StartupCommon'
    # Command  = (opcionális) ha engedélyezett és a bejegyzés hiányzik, ezzel létrehozza
    # Példa: @{ Name = 'Discord'; Enabled = $false; Location = 'Run' }
    StartupApps = @()

    # Start menü és tálca: rögzített appok, sorrendben (a konfigurátor "Start és tálca" füle állítja).
    # Kind: 'lnk' (Start menü parancsikon; Link = relatív út a Programs mappán belül, vagy csak a neve),
    #       'uwp' (AppId = AUMID), 'desktopid' (AppId, pl. 'Microsoft.Windows.Explorer').
    # A Windows a telepítés utáni első bejelentkezéskor alkalmazza; utána szabadon átrendezhető, levehető.
    # Példa: @{ Name = 'Discord'; Kind = 'lnk'; Link = 'Discord Inc\Discord.lnk'; Start = $true; Taskbar = $true }
    Pins = @{
        TaskbarReplace = $true   # $true: a tálcán csak ezek legyenek (az alapértelmezett Edge/Store/Fájlkezelő helyett)
        Items          = @()
    }

    # Kézi telepítők: a setup LEGVÉGÉN indulnak, minden automatikus lépés után.
    # Ezeken végig kell kattintani; a setup megvárja, amíg végzel.
    ManualInstallers = @(
        @{
            Name          = 'Canon TS3300 series (nyomtató + szkenner)'
            Url           = 'https://pdisp01.c-wss.com/gdl/WWUFORedirectTarget.do?id=MDEwMDAxMDM2NzA2&cmp=ABX&lang=EN'
            FileName      = 'canon_ts3300_setup.exe'
            WaitFor       = @('Msetup4', 'MSetup', 'MSetup64')   # a Canon telepítő folyamatai: ezek végét is megvárja
            SkipIfPrinter = 'Canon TS3300*'                     # ha már van ilyen nyomtató, kihagyja
        }
    )

    UpgradeAll  = $true     # a végén: winget upgrade --all
    RebootAtEnd = $true     # a végén automatikus újraindítás (60 mp visszaszámlálással)
}
