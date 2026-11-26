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
│  ├─ setup.psd1             # ← EZT szerkeszd: programok, telepítők, nyomtató, energia...
│  ├─ debloat.json           # Win11Debloat beállítások (leírás: docs/debloat.md)
│  └─ office.xml             # Microsoft 365 telepítés, magyar nyelvvel
├─ custom/                   # saját .ps1 lépések (lásd custom/README.md)
├─ lib/WinSetup.psm1         # segédfüggvények
├─ tools/
│  ├─ Test-DebloatConfig.ps1 # config ↔ Win11Debloat verzió ellenőrzés
│  ├─ Test-Resolvers.ps1     # élnek-e még a letöltési linkek
│  ├─ New-TestIso.ps1        # teszt ISO VirtualBoxhoz (a pendrive helyett)
│  └─ sandbox.wsb            # teszt Windows Sandboxban
├─ docs/
│  ├─ autounattend.md        # pendrive-os, teljesen automatikus telepítés
│  └─ debloat.md             # mit csinál a debloat config
└─ .github/workflows/check.yml  # heti automatikus ellenőrzés
```

## Használat

**A) Teljesen automatikusan, pendrive-ról.** Az `autounattend.xml` végigviszi a Windows
telepítést, és első bejelentkezéskor elindítja a `bootstrap.ps1`-et → lásd
[docs/autounattend.md](docs/autounattend.md).

**B) Már telepített Windowson:** `start.bat`, vagy PowerShellben:

```powershell
irm https://raw.githubusercontent.com/miki549/windows-setup/main/bootstrap.ps1 | iex
```

A setup kapcsolói: `-Reset` (mindent elölről), `-NoReboot`, `-Test` (Windows Update,
visszaállítási pont és újraindítás nélkül).

## Mit csinál, milyen sorrendben

1. A repót bemásolja a `%ProgramData%\WinSetup\repo` mappába, és regisztrál egy bejelentkezéskor
   induló feladatot. Ha közben újraindul a gép, onnan folytatja.
2. Rendszer-visszaállítási pont.
3. Windows Update (első kör, újraindítás nélkül).
4. winget telepítése/javítása (`Repair-WinGetPackageManager`). Friss gépen a winget gyakran még
   nincs regisztrálva.
5. Win11Debloat **rögzített verzióval**, SHA256-ellenőrzéssel, a `config\debloat.json` alapján.
6. Háttérkép.
7. winget programok egyenként (a már telepítetteket kihagyja).
8. Asztali parancsikonok.
9. NVIDIA app: az aktuális telepítő linkjét a hivatalos oldalról olvassa ki, és csendben telepít
   (`-s`). Ha nem sikerül, a tartalék URL-ről tölt. NVIDIA GPU nélkül kihagyja.
10. Egyedi telepítők (XPPen: Inno Setup, `/VERYSILENT`).
11. Nyomtató driver `pnputil`-lal, opcionálisan hálózati nyomtató felvétele.
12. Microsoft 365: `winget install Microsoft.Office --override "/configure config\office.xml"`.
13. Energiaséma és időzítések. Akkumulátoros gépen alapból csak a hálózati (AC) értékeket állítja.
14. `custom\*.ps1` scriptek ABC sorrendben.
15. `winget upgrade --all`.
16. Összefoglaló az asztalra (`setup_osszefoglalo.txt`, `setup_log.txt`). A maradék Windows
    frissítésekhez létrehoz egy SYSTEM-ként futó, indításkor induló feladatot, ami addig
    frissít és indít újra, amíg van frissítés (legfeljebb `MaxPasses` kör), aztán törli magát.
    Végül újraindítás 60 mp múlva (megszakítás: `shutdown /a`).

Minden lépés eredménye a `%ProgramData%\WinSetup\state.json`-ba kerül. **Ha valami nem sikerült**,
javítsd, és futtasd újra a setupot: a kész lépéseket kihagyja, a sikerteleneket újra megpróbálja.
Napló: `%ProgramData%\WinSetup\setup.log`. Visszaállítás: `rstrui.exe` → „WinSetup” pont.

## Testreszabás

Szinte minden a `config\setup.psd1`-ben van, kommentekkel:

- **Programok:** `WingetApps`. A pontos ID-t a `winget search <név>` adja meg.
- **Wingeten nem elérhető telepítő:** új elem az `Installers` tömbbe (`Name`, `Url`, `SilentArgs`).
  A csendes kapcsoló a telepítő típusától függ: Inno Setupnál `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART`,
  NSIS-nél `/S` (nagy S), MSI-nél `/qn`. A típust a fájl Tulajdonságok → Részletek lapján vagy a
  `/?` kapcsolóval lehet kideríteni.
- **Saját lépések:** `.ps1` a `custom\` mappába → [custom/README.md](custom/README.md).
- **Debloat:** [docs/debloat.md](docs/debloat.md).

### Canon nyomtató

A Canon telepítője nem tud csendben futni, ezért csak a drivert telepítjük:

1. Indítsd el a Canon telepítőt, és **hagyd nyitva az első ablakot**. Ilyenkor kicsomagolta magát a
   `%TEMP%` egyik almappájába. Keresd meg azt a mappát, amiben `.inf` fájlok vannak (Intéző →
   `%TEMP%` → keresés: `*.inf`), és másold ki az egész mappát. Ezután zárd be a telepítőt.
   (Sok Canon `.exe`-t a 7-Zip közvetlenül is ki tud csomagolni.)
2. Csomagold zipbe, töltsd fel a `setup-files` release-be, és írd az URL-t a `Printers.DriverZipUrl`-be.
3. `DriverName`: a pontos drivernév. Az `.inf` fájlban a modellnevek között találod meg, vagy egy gépen
   egyszer telepítve: `Get-PrinterDriver | Select-Object Name`.
4. **USB-s nyomtatónál** a `PrinterIp`-t hagyd üresen: a driver előre fel lesz téve, és a nyomtató
   csatlakoztatáskor magától települ. **Hálózatinál** add meg az IP-t (érdemes fix IP-t adni neki a routerben).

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
- **Teljes folyamat VirtualBoxban:** `.\tools\New-TestIso.ps1 -UnattendXml <útvonal>` készít egy kis ISO-t
  az `autounattend.xml`-lel és a repó helyi másolatával. Ezt a Windows ISO mellé második optikai
  meghajtóként kell csatolni. Részletesen: [docs/autounattend.md](docs/autounattend.md).

## Ismert gyenge pontok

- A **Vencord** telepítője nem szereti, ha rendszergazdaként fut. Ha hibát jelez, a Discord első
  indítása után futtasd kézzel, vagy vedd ki a listából.
- A GPU drivert a Windows Update teszi fel. A legfrissebb Game Ready drivert az NVIDIA app kínálja fel.
- Ha az NVIDIA átalakítja a letöltőoldalát, a setup a tartalékot használja, a heti ellenőrzés pedig jelez.
