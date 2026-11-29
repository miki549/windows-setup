# ============================================================
# Katalógus a grafikus konfigurátorhoz (tools\Build-WinSetupUSB.ps1).
# EZT a fájlt bővítsd, ha új programot akarsz a listában látni.
# A GUI ebből építi a kipipálható listát; semmi mást nem kell szerkesztened.
#   Name     = ami a listában megjelenik
#   Id       = winget csomag ID (winget search <név>)
#   Category = melyik csoportba kerüljön a listában
#   Default  = $true  -> alapból kipipálva
# ============================================================
@{
    Apps = @(
        # --- Böngészők ---
        @{ Name = 'Google Chrome';         Id = 'Google.Chrome';                    Category = 'Böngésző';     Default = $true  }
        @{ Name = 'Mozilla Firefox';       Id = 'Mozilla.Firefox';                  Category = 'Böngésző';     Default = $false }
        @{ Name = 'Brave';                 Id = 'Brave.Brave';                      Category = 'Böngésző';     Default = $false }
        # --- Kommunikáció ---
        @{ Name = 'Discord';               Id = 'Discord.Discord';                  Category = 'Kommunikáció'; Default = $true  }
        @{ Name = 'Vencord (Discord mod)'; Id = 'Vendicated.Vencord';               Category = 'Kommunikáció'; Default = $true  }
        @{ Name = 'Signal';                Id = 'OpenWhisperSystems.Signal';        Category = 'Kommunikáció'; Default = $true  }
        @{ Name = 'Telegram';              Id = 'Telegram.TelegramDesktop';         Category = 'Kommunikáció'; Default = $false }
        @{ Name = 'Zoom';                  Id = 'Zoom.Zoom';                        Category = 'Kommunikáció'; Default = $false }
        # --- Fejlesztés ---
        @{ Name = 'Visual Studio Code';    Id = 'Microsoft.VisualStudioCode';       Category = 'Fejlesztés';   Default = $true  }
        @{ Name = 'Git';                   Id = 'Git.Git';                          Category = 'Fejlesztés';   Default = $true  }
        @{ Name = 'WinSCP';                Id = 'WinSCP.WinSCP';                    Category = 'Fejlesztés';   Default = $true  }
        @{ Name = 'Oracle VirtualBox';     Id = 'Oracle.VirtualBox';                Category = 'Fejlesztés';   Default = $true  }
        @{ Name = 'Python 3.12';           Id = 'Python.Python.3.12';               Category = 'Fejlesztés';   Default = $false }
        @{ Name = 'Node.js (LTS)';         Id = 'OpenJS.NodeJS.LTS';                Category = 'Fejlesztés';   Default = $false }
        @{ Name = 'Windows Terminal';      Id = 'Microsoft.WindowsTerminal';        Category = 'Fejlesztés';   Default = $false }
        @{ Name = 'PowerToys';             Id = 'Microsoft.PowerToys';              Category = 'Fejlesztés';   Default = $false }
        # --- JetBrains IDE-k (2025 óta egyetlen, egységes kiadás: az alapfunkciók ingyenesek,
        #     a fizetős funkciókhoz előfizetés kell; a licencet az IDE-ben/Toolboxban aktiválod) ---
        @{ Name = 'JetBrains Toolbox';     Id = 'JetBrains.Toolbox';                Category = 'JetBrains';    Default = $true  }
        @{ Name = 'IntelliJ IDEA';         Id = 'JetBrains.IntelliJIDEA';           Category = 'JetBrains';    Default = $true  }
        @{ Name = 'PyCharm';               Id = 'JetBrains.PyCharm';                Category = 'JetBrains';    Default = $true  }
        @{ Name = 'WebStorm';              Id = 'JetBrains.WebStorm';               Category = 'JetBrains';    Default = $false }
        @{ Name = 'DataGrip';              Id = 'JetBrains.DataGrip';               Category = 'JetBrains';    Default = $false }
        @{ Name = 'CLion';                 Id = 'JetBrains.CLion';                  Category = 'JetBrains';    Default = $false }
        @{ Name = 'Rider';                 Id = 'JetBrains.Rider';                  Category = 'JetBrains';    Default = $false }
        @{ Name = 'GoLand';                Id = 'JetBrains.GoLand';                 Category = 'JetBrains';    Default = $false }
        @{ Name = 'PhpStorm';              Id = 'JetBrains.PhpStorm';               Category = 'JetBrains';    Default = $false }
        @{ Name = 'RustRover';             Id = 'JetBrains.RustRover';              Category = 'JetBrains';    Default = $false }
        # --- Média, kreatív ---
        @{ Name = 'GIMP';                  Id = 'GIMP.GIMP';                        Category = 'Média';        Default = $true  }
        @{ Name = 'HandBrake';             Id = 'HandBrake.HandBrake';              Category = 'Média';        Default = $true  }
        @{ Name = 'LosslessCut';           Id = 'ch.LosslessCut';                   Category = 'Média';        Default = $true  }
        @{ Name = 'CapCut';                Id = 'ByteDance.CapCut';                 Category = 'Média';        Default = $true  }
        @{ Name = 'VLC';                   Id = 'VideoLAN.VLC';                     Category = 'Média';        Default = $false }
        @{ Name = 'OBS Studio';            Id = 'OBSProject.OBSStudio';             Category = 'Média';        Default = $false }
        @{ Name = 'Audacity';              Id = 'Audacity.Audacity';                Category = 'Média';        Default = $false }
        @{ Name = 'Spotify';               Id = 'Spotify.Spotify';                  Category = 'Média';        Default = $false }
        # --- Játék ---
        @{ Name = 'Steam';                 Id = 'Valve.Steam';                      Category = 'Játék';        Default = $true  }
        @{ Name = 'Epic Games Launcher';   Id = 'EpicGames.EpicGamesLauncher';      Category = 'Játék';        Default = $false }
        # --- Segédprogramok ---
        @{ Name = 'Revo Uninstaller';      Id = 'RevoUninstaller.RevoUninstaller';  Category = 'Segéd';        Default = $true  }
        @{ Name = 'WinRAR';                Id = 'RARLab.WinRAR';                    Category = 'Segéd';        Default = $true  }
        @{ Name = '7-Zip';                 Id = '7zip.7zip';                        Category = 'Segéd';        Default = $false }
        @{ Name = 'Notepad++';             Id = 'Notepad++.Notepad++';              Category = 'Segéd';        Default = $true  }
        @{ Name = 'Bitwarden';             Id = 'Bitwarden.Bitwarden';              Category = 'Segéd';        Default = $true  }
        @{ Name = 'Google Drive';          Id = 'Google.GoogleDrive';               Category = 'Segéd';        Default = $true  }
        @{ Name = 'AnyDesk';               Id = 'AnyDesk.AnyDesk';                  Category = 'Segéd';        Default = $true  }
        @{ Name = 'Tailscale';             Id = 'Tailscale.Tailscale';              Category = 'Segéd';        Default = $true  }
    )

    # Asztali parancsikonok. Csak akkor jön létre, ha a hozzá tartozó program (RequiresId)
    # ki van pipálva ÉS a cél létezik telepítés után.
    Shortcuts = @(
        @{ Name = 'LosslessCut'; RequiresId = 'ch.LosslessCut';     Target = '%LOCALAPPDATA%\Microsoft\WinGet\Packages\ch.LosslessCut_Microsoft.Winget.Source_8wekyb3d8bbwe\LosslessCut.exe' }
        @{ Name = 'HandBrake';   RequiresId = 'HandBrake.HandBrake'; Target = '%ProgramFiles%\HandBrake\HandBrake.exe' }
    )

    # Office: választható termékek (az Office Deployment Tool "Product ID"-jei)
    # Channel: a termékhez tartozó ODT csatorna. A volume (LTSC) termékekhez KÖTELEZŐ a
    # PerpetualVL csatorna, különben az Office telepítő hibát ad.
    OfficeProducts = @(
        @{ Name = 'Office Professional Plus 2016/365 (retail)';   Id = 'ProPlusRetail';       Channel = 'Current';         Default = $true  }
        @{ Name = 'Office LTSC Professional Plus 2021 (volume)';  Id = 'ProPlus2021Volume';   Channel = 'PerpetualVL2021'; Default = $false }
        @{ Name = 'Office LTSC Professional Plus 2024 (volume)';  Id = 'ProPlus2024Volume';   Channel = 'PerpetualVL2024'; Default = $false }
        @{ Name = 'Microsoft 365 Apps (vállalati)';              Id = 'O365ProPlusRetail';   Channel = 'Current';         Default = $false }
    )

    # Office appok. A ki NEM pipáltak ExcludeApp-ként kerülnek az office.xml-be.
    OfficeApps = @(
        @{ Name = 'Word';       Id = 'Word';       Default = $true  }
        @{ Name = 'Excel';      Id = 'Excel';      Default = $true  }
        @{ Name = 'PowerPoint'; Id = 'PowerPoint'; Default = $true  }
        @{ Name = 'Access';     Id = 'Access';     Default = $true  }
        @{ Name = 'Outlook';    Id = 'Outlook';    Default = $false }
        @{ Name = 'OneNote';    Id = 'OneNote';    Default = $false }
        @{ Name = 'Publisher';  Id = 'Publisher';  Default = $false }
    )

    # Office nyelvek (ODT Language ID). A kipipáltak kerülnek bele.
    OfficeLanguages = @(
        @{ Name = 'Magyar'; Id = 'hu-hu'; Default = $true  }
        @{ Name = 'Angol';  Id = 'en-us'; Default = $true  }
    )

    # A Windows saját appjai, amiket a "Start és tálca" fülön rögzíteni lehet.
    # Kind: 'uwp' (AppId = AUMID) vagy 'desktopid' (AppId = asztali app azonosító).
    PinBuiltins = @(
        @{ Name = 'Fájlkezelő';      Kind = 'desktopid'; AppId = 'Microsoft.Windows.Explorer' }
        @{ Name = 'Gépház';          Kind = 'uwp';       AppId = 'windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel' }
        @{ Name = 'Terminál';        Kind = 'uwp';       AppId = 'Microsoft.WindowsTerminal_8wekyb3d8bbwe!App' }
        @{ Name = 'Számológép';      Kind = 'uwp';       AppId = 'Microsoft.WindowsCalculator_8wekyb3d8bbwe!App' }
        @{ Name = 'Jegyzettömb';     Kind = 'uwp';       AppId = 'Microsoft.WindowsNotepad_8wekyb3d8bbwe!App' }
        @{ Name = 'Paint';           Kind = 'uwp';       AppId = 'Microsoft.Paint_8wekyb3d8bbwe!App' }
        @{ Name = 'Fényképek';       Kind = 'uwp';       AppId = 'Microsoft.Windows.Photos_8wekyb3d8bbwe!App' }
        @{ Name = 'Kamera';          Kind = 'uwp';       AppId = 'Microsoft.WindowsCamera_8wekyb3d8bbwe!App' }
        @{ Name = 'Kivágóeszköz';    Kind = 'uwp';       AppId = 'Microsoft.ScreenSketch_8wekyb3d8bbwe!App' }
        @{ Name = 'Microsoft Store'; Kind = 'uwp';       AppId = 'Microsoft.WindowsStore_8wekyb3d8bbwe!App' }
        @{ Name = 'Microsoft Edge';  Kind = 'desktopid'; AppId = 'MSEdge' }
    )
}
