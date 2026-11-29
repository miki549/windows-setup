# Win11Debloat config – mit csinál

A setup a Win11Debloatot **rögzített verzióval** futtatja (`config\setup.psd1` → `Debloat.Tag` és
`Debloat.Sha256`), a beállításokat a `config\debloat.json`-ból veszi. Az alábbiak a
2026.10.30-as verzió leírásai alapján készültek.

A grafikus konfigurátor „Windows beállítások” fülén mindez pipálható, magyar magyarázattal. Ott a
`config\debloat.json` az **alapérték**; a pendrive-ra a GUI-ban beállított változat kerül. A fül
listája a `config\debloat-catalog.json`-ból épül, ami a rögzített verzió `Features.json` /
`Apps.json` fájljaiból készült. **Ha a `Debloat.Tag`-et új verzióra emeled**, a katalógust is
frissíteni kell (az új tweakek addig nem jelennek meg a GUI-ban; a régiek továbbra is működnek,
ha a Win11Debloat még ismeri őket – ezt a `tools\Test-DebloatConfig.ps1` ellenőrzi).

## Fontos tudnivaló a config formátumáról

- Ha egy tweak nevét a Win11Debloat nem ismeri, **szó nélkül kihagyja**. Ha egy app ID-t nem
  ismer, csak egy sárga figyelmeztetést ír ki. Egy verzióváltás után tehát a beállításaid egy része
  csendben elmaradhat. Ezt szűri ki a `tools\Test-DebloatConfig.ps1` és a heti GitHub Actions ellenőrzés.
- A korábbi configodban 17 app ID-t már nem ismert fel. Ezeket a `config\debloat.json`-ban javítottam:
  - **átnevezve:** Facebook → `FACEBOOK.FACEBOOK`, Instagram → `Facebook.Instagram`,
    Netflix → `4DF9E0F8.Netflix`, Spotify → `SpotifyAB.SpotifyMusic`, TikTok → `BytedancePte.Ltd.TikTok`,
    Disney → `Disney.37853FC22B2CE`, Royal Revolt → `flaregamesGmbH.RoyalRevolt`
  - **törölve, mert fölösleges:** `Microsoft.Copilot` (a `DisableCopilot` tweak eltávolítja),
    `Microsoft.News` (a `Microsoft.BingNews` benne maradt)
  - **törölve, mert már nem támogatott:** EclipseManager, fitbit, Plex, Shazam, Twitter, Viber,
    Wunderlist, XING
- A tweakek és appok egyéb választásaidhoz nem nyúltam.

## A bekapcsolt tweakek

**Házirenddel működő beállítások.** Az alábbiak közül a 🔒-lel jelölteket a Win11Debloat
csoportházirenddel (policy) állítja be. Ezek a Gépházban szürkék lesznek, „A beállítások egy részét a
szervezet kezeli” felirattal. Visszaállítani csak a Win11Debloattal vagy a registryben lehet.

### Adatvédelem, javasolt tartalom
| Tweak | Mit csinál |
|---|---|
| `DisableTelemetry` | Kikapcsolja a diagnosztikai adatgyűjtést, a tevékenységelőzményeket, az alkalmazásindítás-követést és a célzott hirdetéseket, és letiltja a telemetriás ütemezett feladatokat. Insider buildeken blokkolhatja a frissítéseket. |
| `DisableSuggestions` | Eltünteti a tippeket, a reklámjellegű értesítéseket és emlékeztetőket, és megakadályozza a „javasolt” appok automatikus telepítését. |
| `DisableLockscreenTips` | Kikapcsolja a zárolási képernyő Spotlightját és a tippeket/érdekességeket. |
| `DisableSettings365Ads` | Elrejti a Microsoft 365 / Copilot hirdetéseket a Gépház kezdőlapján. |
| `DisableEdgeAds` 🔒 | Kikapcsolja az Edge reklámjait, javaslatait és az MSN hírfolyamot. |
| `DisableLocationServices` 🔒 | **Rendszerszinten** kikapcsolja a helymeghatározást, és megtiltja az appoknak a hozzáférést. Az automatikus időzóna, az időjárás és a térkép sem fogja tudni, hol vagy. |
| `DisableFindMyDevice` 🔒 | Kikapcsolja az Eszközkeresőt (a gép helyét rendszeresen elküldi a Microsoftnak). **Laptopnál** ez azt jelenti, hogy lopás esetén nem tudod megkeresni. |

### Rendszer
| Tweak | Mit csinál |
|---|---|
| `DisableFastStartup` | Kikapcsolja a gyors rendszerindítást (hibernált kernel). A hidegindítás kicsit lassabb, cserébe a leállítás valódi leállítás, ami dual bootnál és drivercseréknél jobb. |
| `DisableStickyKeys` | Az 5× Shift nem dobja fel a Beragadó billentyűk ablakot (játék közben hasznos). |
| `EnableWindowsSubsystemForLinux` | Bekapcsolja a WSL-t (opcionális Windows-szolgáltatás, újraindítás kell). |
| `DisableBitlockerAutoEncryption` | Megakadályozza a BitLocker automatikus eszköztitkosítását. A már titkosított lemezt **nem** fejti vissza, ezért az új telepítésnél ezt az `autounattend.xml` már a telepítés közben beállítja (lásd docs/autounattend.md). |

### Start menü, keresés
| Tweak | Mit csinál |
|---|---|
| `DisableBing` 🔒 | Kiveszi a Bing webes találatokat és a Copilotot a Start keresőből, és eltávolítja a `Microsoft.BingSearch` csomagot. |
| `DisableStoreSearchSuggestions` | Nem ajánl Microsoft Store appokat a keresésben. |
| `DisableStartPhoneLink` | Kiveszi a Telefonos kapcsolat panelt a Start menüből (ha van párosított telefonod). |
| `ClearStart` | Minden rögzített ikont levesz a Start menüből, **csak a te fiókodnál**. |
| `DisableStartRecommended` 🔒 | Elrejti a Start menü „Ajánlott” részét (legutóbbi fájlok, új appok, ajánlások). |

### Tálca
| Tweak | Mit csinál |
|---|---|
| `TaskbarAlignLeft` | A tálca ikonjai balra kerülnek (Windows 10-es elrendezés). |
| `DisableWidgets` | Kikapcsolja a widgeteket (időjárás/hírek gomb a tálcán és a zárolási képernyőn). |
| `HideSearchTb` | Elrejti a keresés ikont a tálcáról (a Win billentyű + gépelés ugyanúgy keres). |
| `HideTaskview` | Elrejti a Feladatnézet gombot (Win+Tab továbbra is működik). |
| `EnableEndTask` | A tálcán jobb klikkre megjelenik a „Feladat befejezése” (kényszerített bezárás). |

### Fájlkezelő, megjelenés
| Tweak | Mit csinál |
|---|---|
| `ShowKnownFileExt` | Megjeleníti az ismert fájltípusok kiterjesztését (pl. `.exe`, `.pdf`). |
| `ShowHiddenFolders` | Megjeleníti a rejtett fájlokat, mappákat és meghajtókat. |
| `EnableDarkMode` | Sötét téma a rendszernek és az appoknak. |
| `DisableDesktopSpotlight` 🔒 | Kikapcsolja a Windows Spotlight asztali hátteret (a setup úgyis saját háttérképet állít be). |

### Játék
| Tweak | Mit csinál |
|---|---|
| `DisableGameBarIntegration` | Nem jön fel az „ms-gamebar” ablak játékindításkor vagy kontroller csatlakoztatásakor (a Game Bar el van távolítva). |
| `DisableDVR` 🔒 | Kikapcsolja az Xbox játék- és képernyőfelvételt (felvételre ott az NVIDIA app). |

### AI funkciók
| Tweak | Mit csinál |
|---|---|
| `DisableCopilot` | Letiltja és **eltávolítja** a Copilot appot. |
| `DisableRecall` 🔒 | Letiltja a Recallt (képernyő-előzmények AI-kereséssel). |
| `DisableClickToDo` 🔒 | Letiltja a Click To Do-t (AI szöveg- és képelemzés a képernyőn). |
| `DisableAISvcAutoStart` | A `WSAIFabricSvc` AI-szolgáltatást kézi indításúra állítja, így nem indul a Windowszal. |
| `DisableEdgeAI` 🔒 | Kikapcsolja az Edge AI-funkcióit (Copilot oldalsáv stb.). |
| `DisableNotepadAI` 🔒 | Kikapcsolja a Jegyzettömb AI-írássegédjét. |
| `DisablePaintAI` 🔒 | Kikapcsolja a Paint AI-képgenerálását és -szerkesztését. |

### Deployment
| Beállítás | Jelentése |
|---|---|
| `UserSelectionIndex: 0` | A tweakek a jelenlegi felhasználóra vonatkoznak. |
| `AppRemovalScopeIndex: 0` | Az appokat **minden** felhasználótól eltávolítja. |
| `CreateRestorePoint: true` | A Win11Debloat is készít visszaállítási pontot (a setup a legelején már készített egyet). |
| `RestartExplorer: true` | A végén újraindítja az Intézőt, hogy a tálca/Start változások azonnal látszódjanak. |

## Amit még bekapcsolhatsz (nincs a configodban)

A teljes listát a `tools\Test-DebloatConfig.ps1` kiírja. Néhány, ami a te gépedhez illhet:

| Tweak | Mit csinál |
|---|---|
| `DisableChromeAI` | Kikapcsolja a Chrome AI-funkcióit (Chrome-ot telepítesz). |
| `DisableMouseAcceleration` | Kikapcsolja az „Egérmutató pontosságának növelése” gyorsítást (játékhoz). |
| `RevertContextMenu` | Visszahozza a Windows 10-es jobbklikk-menüt („További beállítások” nélkül). |
| `HideChat` | Elrejti a Csevegés/Meet Now ikont. |
| `DisableStartupDelay` | Nincs késleltetés az automatikusan induló programoknál. |
| `ExplorerToThisPC` | Az Intéző az „Ez a gép” nézettel nyílik meg. |
| `EnableWindowsSandbox` | Bekapcsolja a Windows Sandboxot (a setup teszteléséhez is jó, lásd README). |

## Eltávolított beépített appok

A `config\debloat.json` `Apps` listája. A külső gyártós (HP, Dell, Lenovo...) és reklámappokon túl
ezek a Windowsba gyárilag beépített appok mennek:

- **Xbox:** Xbox app (`Microsoft.GamingApp`), Game Bar (`Microsoft.XboxGamingOverlay`, `Microsoft.XboxGameOverlay`)
- **Microsoft-szolgáltatások:** OneDrive, Outlook (új), Teams, Microsoft 365 (Office Hub), Microsoft 365 Companions,
  To Do, OneNote, Clipchamp, Power Automate, PC Manager, Dev Home, Családi biztonság, Gyorssegéd
- **Telefon:** Telefonos kapcsolat (`Microsoft.YourPhone`), Mobileszközök (`MicrosoftWindows.CrossDevice`)
- **Widgetek:** `MicrosoftWindows.Client.WebExperience`, `Microsoft.StartExperiencesApp`
- **Egyéb:** Első lépések, Visszajelzési központ, Térképek, Óra, Hangrögzítő, Öntapadó jegyzetek (Sticky Notes),
  Filmek és TV, Solitaire, Bing-appok (Hírek, Időjárás...), Windows App / Távoli asztal (Store),
  és a megszűnt appok (Posta és Naptár, Személyek, Paint 3D, Skype)

**Szándékosan megmaradnak** (a Win11Debloat is „nem ajánlott” vagy hasznos eszköz):

| App | Miért marad |
|---|---|
| Microsoft Store | Ezen keresztül frissül a winget (App Installer) és sok rendszerkomponens. |
| Edge | A Windows részei (súgó, widgetek, egyes beállítások) erre támaszkodnak; eltávolítása nem támogatott. |
| Terminal | Fejlesztéshez kell; a PowerShell/cmd alapértelmezett ablaka. |
| Xbox Identity Provider, Xbox TCUI, Game Speech Window | Láthatatlan keretrendszerek. Néhány Steames játék is ezekkel lép be Xbox-fiókba (pl. Forza, Halo, Minecraft); nélkülük nem indulnak. |
| Fényképek, Számológép, Jegyzettömb, Paint, Képmetsző, Médialejátszó, Kamera | Alap eszközök, a te programlistádban nincs helyettük másik (képnézegető, médialejátszó, webkamera-teszt). |
| Súgó kérése (`Microsoft.GetHelp`) | A Windows hibaelhárítói használják. |

Ha mégis el akarsz távolítani valamit, az app ID-ját a `tools\Test-DebloatConfig.ps1` kiírja.

## Hogyan módosítsd kényelmesen

1. Indítsd el a rögzített verzió grafikus felületét (VM-ben vagy Windows Sandboxban), ott minden
   opciónál van súgó.
2. Állítsd be, amit szeretnél, majd a felületen exportáld a configot (Import/Export config).
3. Másold a JSON-t a `config\debloat.json` helyére, és futtasd: `.\tools\Test-DebloatConfig.ps1`.

## Verzióváltás

```powershell
.\tools\Test-DebloatConfig.ps1 -Tag latest
```

Ha minden rendben van, kiírja az új `Tag` és `Sha256` értéket. Ezt a kettőt írd be a
`config\setup.psd1`-be. Ha hibát talál (átnevezett tweak vagy app), azt előbb javítsd a configban.
