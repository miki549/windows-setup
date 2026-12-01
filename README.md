# windows-setup

Friss Windows teljesen automatikus személyre szabása: frissítések, debloat, programok, driverek,
Office és saját lépések. Kattintás nélkül fut, újraindítás után folytatja magát, a végén
összefoglalót tesz az asztalra.

```
windows-setup/
├─ setup.ps1                 # a fő script (ehhez ritkán kell nyúlni)
├─ bootstrap.ps1             # autounattend FirstLogon / egysoros indító
├─ start.bat                 # már telepített gépen: dupla katt
├─ config/
│  ├─ setup.psd1             # programok, telepítők, nyomtató, energia... (a GUI is ezt írja)
│  ├─ catalog.psd1           # a grafikus konfigurátor választéka (ezt bővítsd új programhoz)
│  ├─ debloat.json           # Win11Debloat beállítások (leírás: docs/debloat.md)
│  ├─ debloat-catalog.json   # a GUI "Windows beállítások" listája (magyar feliratokkal)
│  ├─ office.xml             # Office (Word, Excel, PowerPoint, Access), magyar + angol
│  └─ autounattend.template.xml # sablon: fiók, jelszó, gépnév, Wi-Fi (a GUI tölti ki)
├─ custom/                   # saját .ps1 lépések (lásd custom/README.md)
├─ lib/WinSetup.psm1         # segédfüggvények
├─ tools/
│  ├─ Test-DebloatConfig.ps1 # config ↔ Win11Debloat verzió ellenőrzés
│  ├─ Test-Resolvers.ps1     # élnek-e még a letöltési linkek
│  ├─ Build-WinSetupUSB.ps1  # GRAFIKUS konfigurátor + pendrive készítő
│  ├─ gui/MainWindow.xaml    # a konfigurátor ablakának leírása
│  ├─ New-WinSetupUsb.ps1    # a bootolható pendrive elkészítése (a GUI hívja)
│  ├─ New-TestIso.ps1        # teszt ISO (a pendrive helyett)
│  ├─ Start-HyperVTest.ps1   # teljes teszt Hyper-V-ben egy paranccsal
│  ├─ Get-HyperVTestLogs.ps1 # a teszt VM naplóinak kimásolása
│  └─ sandbox.wsb            # teszt Windows Sandboxban
├─ docs/
│  ├─ autounattend.md        # pendrive-os, teljesen automatikus telepítés
│  └─ debloat.md             # mit csinál a debloat config
└─ .github/workflows/check.yml  # heti automatikus ellenőrzés
```

## Használat

**A) Grafikusan, pendrive készítésével (ajánlott).** Rendszergazdai PowerShellből:

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Build-WinSetupUSB.ps1
```

Egy ablakban kipipálod, milyen programok legyenek (akár a mostani gépedről beolvasva), milyen
Office (verzió, nyelv, appok), kell-e Canon, mi a fióknév, és kiválasztod a pendrive-ot. Két gomb:

- **Teljes pendrive (Windows + beállítások):** letörli a pendrive-ot, bootolható Windows 11
  telepítővé alakítja, és ráteszi a személyre szabást (lassú).
- **Csak beállítások frissítése:** egy kész telepítő pendrive-on csak a személyre szabást cseréli,
  a Windowshoz nem nyúl (pár másodperc).

A beállításaidat megjegyzi, így egy apró módosítás tényleg gyors. A kész pendrive-ot bedugod a
célgépbe, a boot menüből az USB-t választod, és a telepítés magától végigmegy.
Részletek: [docs/pendrive.md](docs/pendrive.md).

**B) Teljesen automatikusan, kézzel készített pendrive-ról.** Az `autounattend.xml` végigviszi a
Windows telepítést, és első bejelentkezéskor elindítja a `bootstrap.ps1`-et → lásd
[docs/autounattend.md](docs/autounattend.md).

**C) Már telepített Windowson:** `start.bat`, vagy PowerShellben:

```powershell
irm https://raw.githubusercontent.com/miki549/windows-setup/main/bootstrap.ps1 | iex
```

A setup kapcsolói: `-Reset` (mindent elölről), `-NoReboot`, `-Test` (Windows Update,
visszaállítási pont és újraindítás nélkül).

## Mit csinál, milyen sorrendben

1. A repót bemásolja a `%ProgramData%\WinSetup\repo` mappába, és regisztrál egy bejelentkezéskor
   induló feladatot. Ha közben újraindul a gép, onnan folytatja.
2. Rendszer-visszaállítási pont.
3. Windows Update első kör: alapból **kimarad** (`WindowsUpdate.AtStart = $false`), hogy a
   telepítések rögtön induljanak; a frissítések a setup utáni újraindítástól a háttérben futnak.
4. winget: ha a gépen lévő működik, azt használja, és csak megpróbálja frissíteni
   (`Repair-WinGetPackageManager`); ennek hibája nem állítja meg a setupot. Ha nem működik,
   javítja (3 kísérlet, a háttérben futó winget folyamatok leállításával).
5. Win11Debloat **rögzített verzióval**, SHA256-ellenőrzéssel, a `config\debloat.json` alapján.
   Ha a OneDrive az eltávolítandók között van, de a Win11Debloat nem tudta leszedni, a setup a
   OneDrive saját eltávolítójával távolítja el.
6. Háttérkép, majd a `TaskbarUnpin` listában lévő ikonok (Microsoft Store, Edge) levétele a tálcáról.
7. winget programok egyenként (a már telepítetteket kihagyja).
8. Asztali parancsikonok. Ha a megadott úton nincs meg az exe, a szokásos telepítési
   mappákban keresi név alapján.
9. NVIDIA app: az aktuális telepítő linkjét a hivatalos oldalról olvassa ki, és csendben telepít
   (`-s`). Ha nem sikerül, a tartalék URL-ről tölt. NVIDIA GPU nélkül kihagyja.
10. Egyedi telepítők (XPPen: Inno Setup, `/VERYSILENT`).
11. Nyomtató driver `pnputil`-lal, ha a `Printers` listában van ilyen (most üres).
12. Office: az Office Deployment Tool (`setup.exe`) letöltése közvetlenül a Microsofttól (aláírás-ellenőrzéssel), majd `setup.exe /configure config\office.xml`. Nem függ a wingettől.
13. Energiaséma és időzítések: pontosan a `Power` szakaszban (a konfigurátor „Rendszer” fülén)
    megadott séma, kijelző- és alvási idők, hálózatról és akkuról külön. Laptopon, ha a
    `RefreshRate` be van kapcsolva, egy ütemezett feladat a kijelző frekvenciáját is az
    áramforráshoz igazítja (töltőről / akkuról).
14. Felhasználói fájlok (pl. `.ssh`) a `%USERPROFILE%`-ba, szigorított jogosultságokkal; majd Git:
    `user.name`/`user.email`, és a `Git.Repos` repók klónozása (alapból a `%USERPROFILE%\repositories` mappába).
15. VS Code bővítmények (`VsCodeExtensions`), a hiányzók telepítése.
16. Tailscale: ha van auth key (`config\tailscale-authkey.txt`, a konfigurátor teszi oda),
    `tailscale up --authkey=…`; sikeres csatlakozás után a kulcsot törli a gépről.
17. `winget upgrade --all`.
18. Indítópult: a `StartupApps` listában szereplő programok indulásának engedélyezése / tiltása.
19. Start menü és tálca: a `Pins` listában lévő appok rögzítése (a Windows a következő bejelentkezéskor
    teszi ki őket; utána szabadon módosíthatók).
20. **Kézi telepítők** (most a Canon): letölti, elindítja, és megvárja, amíg végigkattintod.
21. `custom\*.ps1` scriptek a `CustomScripts.Order` sorrendjében (ha nincs megadva, ABC sorrendben) –
    szándékosan a legutolsó lépés, minden más után.
22. Összefoglaló az asztalra (`setup_osszefoglalo.txt`, `setup_log.txt`). A Windows
    frissítésekhez létrehoz egy SYSTEM-ként futó, indításkor induló feladatot, ami addig
    frissít és indít újra, amíg van frissítés (legfeljebb `MaxPasses` kör), aztán törli magát.
    Végül újraindítás 60 mp múlva (megszakítás: `shutdown /a`).

Minden lépés eredménye a `%ProgramData%\WinSetup\state.json`-ba kerül. **Ha valami nem sikerült**,
a setup az asztalra tesz egy **„WinSetup ujrafuttatasa”** ikont: ezzel újraindítva a kész lépéseket
kihagyja, a sikerteleneket újra megpróbálja.
Naplók: `%ProgramData%\WinSetup\setup.log`, `bootstrap.log`, `Win11Debloat.log`; a válaszfájl
lépései: `C:\Windows\Setup\Scripts\*.log`. Visszaállítás: `rstrui.exe` → „WinSetup” pont.

## Testreszabás

Szinte minden a `config\setup.psd1`-ben van, kommentekkel:

- **Programok:** `WingetApps`. A pontos ID-t a `winget search <név>` adja meg.
- **Wingeten nem elérhető telepítő:** új elem az `Installers` tömbbe (`Name`, `Url`, `SilentArgs`).
  A csendes kapcsoló a telepítő típusától függ: Inno Setupnál `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`,
  NSIS-nél `/S` (nagy S), MSI-nél `/qn`. A típust a fájl Tulajdonságok → Részletek lapján vagy a
  `/?` kapcsolóval lehet kideríteni.
- **Saját lépések:** `.ps1` a `custom\` mappába → [custom/README.md](custom/README.md).
- **Debloat:** [docs/debloat.md](docs/debloat.md).

### Canon nyomtató (TS3300 / TS3351)

A Canon telepítője nem tud csendben futni, ezért **kézi telepítőként** szerepel a
`ManualInstallers` listában. A setup a **legvégén**, minden automatikus lépés után letölti a Canon
oldaláról, elindítja, és megvárja, amíg végigkattintod (a naplóban: `KEZI LEPES`). Ha a
„Canon TS3300…” nyomtató már létezik, ez a lépés kimarad.

Ide bármilyen más, csak kattintgatással telepíthető programot is felvehetsz (`Name`, `Url`,
`FileName`, és ha a telepítő egy másik programot indít, annak folyamatneve a `WaitFor`-ba).

A `Printers` lista a csendes, driveres telepítésre való (`DriverZipUrl` + `DriverName` + `PrinterIp`),
ha egyszer olyan nyomtatód lesz, aminek a drivere kicsomagolható.

### XPPen

A `XPPen.exe` Inno Setup 6.3-as telepítő, a csendes kapcsolói be vannak állítva. Ha a driver
telepítésekor mégis feljön a Windows „Telepíti ezt az eszközszoftvert?” kérdése, tedd a kiadó
tanúsítványát a megbízhatók közé:

```powershell
# Egy gépen, ahol már egyszer kézzel telepítetted:
$cat = Get-ChildItem C:\Windows\System32\DriverStore\FileRepository -Recurse -Filter *.cat |
       Where-Object { (Get-AuthenticodeSignature $_.FullName).SignerCertificate.Subject -match 'XP' } |
       Select-Object -First 1
(Get-AuthenticodeSignature $cat.FullName).SignerCertificate | Export-Certificate -FilePath .\xppen.cer
```

Az `xppen.cer`-t töltsd fel, és írd az URL-t az XPPen `TrustCertUrl` mezőjébe.

## Frissen tartás

- **NVIDIA app:** nincs teendő, mindig a hivatalos oldalon lévő aktuális verzió települ. A tartalékot
  verziószám nélküli néven tárold (`NVIDIA_app.exe`), akkor a confighoz sem kell nyúlni.
- **Win11Debloat:** rögzített verzióval fut, így egy új kiadás nem tudja észrevétlenül elrontani.
  Váltás: `.\tools\Test-DebloatConfig.ps1 -Tag latest`, majd a kiírt `Tag`/`Sha256` a `setup.psd1`-be.
- **Heti automatikus ellenőrzés:** a `.github/workflows/check.yml` minden hétfőn Windows gépen ellenőrzi
  a szintaxist, a configot a rögzített és a legújabb Win11Debloat verzióval, és azt, hogy az NVIDIA
  oldalról még kiolvasható-e a link, illetve élnek-e a letöltési URL-ek. Ha valami elromlik,
  a GitHub e-mailt küld, még mielőtt egy éles telepítésnél derülne ki.

## Tesztelés

- **Programtelepítő rész, Windows Sandboxban:** írd át a `tools\sandbox.wsb`-ben a `HostFolder`-t, és
  indítsd el. Tiszta, eldobható Windowsban fut `-Test` módban.
- **Teljes folyamat Hyper-V-ben (ajánlott):** rendszergazdai PowerShellben
  `powershell -ExecutionPolicy Bypass -File .\tools\Start-HyperVTest.ps1`. Újraépíti a teszt ISO-t,
  létrehozza vagy üresre állítja a teszt VM-et, és elindítja. A naplókat utána a
  `tools\Get-HyperVTestLogs.ps1` másolja ki a `_local\vmlogs` mappába.
  Részletesen: [docs/autounattend.md](docs/autounattend.md).

## Ismert gyenge pontok

- A **Vencord** telepítője nem szereti, ha rendszergazdaként fut. Ha hibát jelez, a Discord első
  indítása után futtasd kézzel, vagy vedd ki a listából.
- A GPU drivert a Windows Update teszi fel. A legfrissebb Game Ready drivert az NVIDIA app kínálja fel.
- Ha az NVIDIA átalakítja a letöltőoldalát, a setup a tartalékot használja, a heti ellenőrzés pedig jelez.
