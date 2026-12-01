# Pendrive készítése és frissítése grafikusan

Egy ablakban összeállítod, mi legyen a gépen, és a rendszer elkészíti a bootolható, személyre
szabott Windows 11 telepítő pendrive-ot – vagy egy már kész pendrive-on csak a beállításokat
frissíti. Nem kell scriptet szerkesztened.

## Két művelet

| Gomb | Mit csinál | Mennyi idő |
|---|---|---|
| **Teljes pendrive (Windows + beállítások)** | **Letörli** a pendrive-ot, ráteszi a Windowst a Windows ISO-ból, és a személyre szabást. Ehhez kell a Windows ISO. | 10–50 perc (a pendrive sebességétől függ) |
| **Csak beállítások frissítése** | Egy **már kész** Windows telepítő pendrive-on csak az `autounattend.xml`-t és a `windows-setup` mappát cseréli. Nem formáz, a Windowshoz nem nyúl, ISO sem kell. | pár másodperc |
| **Teszt Hyper-V-ben** | **Pendrive nélkül:** ugyanezt a személyre szabást egy teszt ISO-ra teszi, és a `WinSetup-test` Hyper-V VM-ben (üres lemezzel) végigfuttatja a telepítést. Ehhez kell a Windows ISO. | a telepítés ideje |

Tipikus használat: a Windowst egyszer ráteszed a „Teljes pendrive”-val, utána minden
programlista-, Office- vagy script-módosításhoz elég a „Csak beállítások frissítése”.
A „Csak beállítások” bármilyen Windows telepítő pendrive-on működik (pl. a Media Creation Toollal
vagy Rufusszal készítetten is): ráteszi a személyre szabást.

## Mi kell hozzá

- **Rendszergazdai** PowerShell.
- A teljes módhoz: egy **Windows 11 ISO** (a konfigurátor a Letöltések mappából magától
  megtalálja a legújabb `Win11*.iso`-t) és egy **pendrive, amire ráfér a Windows** (7+ GB).
  Ha nem fér el egyben, a Windows-képet tömöríti (ilyenkor lassabb).

## Indítás

A repó mappájában, rendszergazdai PowerShellben:

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Build-WinSetupUSB.ps1
```

## Az ablak fülei

A fülek az ablak bal oldalán vannak, egymás alatt.

- **Programok:** kategóriánként kipipálható lista. Új programot a `config\catalog.psd1`-be
  felvéve fog megjelenni itt.
  - **„A gépen lévő programok beolvasása”**: a `winget` segítségével összegyűjti, mi van telepítve
    ezen a gépen (fél-egy perc, közben az ablak használható). A listában már szereplőket **✓**
    jelöli; amik nincsenek a katalógusban, alul egy külön csoportba kerülnek, **kipipálatlanul** –
    onnan választod ki, mi kell (a „Mind” / „Egyik sem” gomb segít).
  - Csak a wingetről telepíthető programokat találja meg; a futtatókörnyezeteket (VC++, .NET stb.),
    az Edge-et, az Office-t és a OneDrive-ot szándékosan kihagyja, mert ezeket a setup máshogy kezeli.
- **Office:** be/ki, verzió (termék), nyelvek és appok.
- **Windows beállítások:** a Win11Debloat teljes választéka, magyarul, minden sor alatt egy rövid
  magyarázattal (az egeret a sor fölé víve az eredeti angol leírás is látszik). Két al-fül:
  - **Beállítások:** kategóriánként (Adatvédelem, AI, Start menü, Tálca, Fájlkezelő, Megjelenés,
    Rendszer, Windows Update…) kipipálható beállítások. Ahol több lehetőség közül kell választani
    (pl. a tálca keresője, a Fájlkezelő kezdőhelye), ott egy lenyíló lista van; a „(nem változtat)”
    érték a Windows alapállapotát hagyja.
  - **Eltávolítandó appok:** a Win11Debloat app-listája három csoportban: biztonságosan
    eltávolítható, opcionális (ha nem használod), és nem ajánlott (rendszerösszetevők, pl. Store,
    Terminál). Kereső mező és „Mind” / „Egyik sem” gomb segít.
  - Az alapértékek a repó `config\debloat.json`-jából jönnek. A lista a `config\debloat-catalog.json`
    fájlból épül, ami a setupban rögzített Win11Debloat verzióhoz készült.
- **Indítópult:** melyik program induljon el a géppel (mint a Feladatkezelő „Indítás” lapja).
  - **„Ennek a gépnek az indítópultja”** beolvassa, mi indul most ezen a gépen (Run kulcsok és
    Indítópult mappák), a mostani engedélyezett / letiltott állapottal. Pipa = induljon, üres =
    ne induljon. Amihez a setup ne nyúljon, azt töröld a listából.
  - Kézzel is felvehetsz nevet (pl. `Discord`, `Steam`, `Spotify`) – letiltva kerül be.
  - A setup a `StartupApproved` kulcsba írja az állapotot, ezért a letiltás akkor is érvényes,
    ha a program csak később (pl. az első indításakor) veszi fel magát. Ha egy engedélyezett
    program bejegyzése hiányzik, a setup létrehozza (ha a program már fent van).
- **Start és tálca:** mely appok legyenek rögzítve a Start menüben és a tálcán, sorrendben
  (Fel / Le gombok). Soronként két pipa: **Start** és **Tálca**.
  - **„Átvétel erről a gépről”**: ennek a gépnek a mostani Start menü és tálca rögzítéseit tölti be.
    A tálcára tett Windows-appokat (pl. Számológép) innen nem látja, azokat alul add hozzá.
  - Alul a lenyíló listában ennek a gépnek a Start menü parancsikonjai és a Windows appjai
    (Fájlkezelő, Gépház, Terminál, Számológép…) vannak. Ami ezen a gépen nincs fent, azt a
    parancsikonja nevével írd be (pl. `Visual Studio Code`); a setup a friss gép Start menüjében
    név szerint keresi, és ha nem találja, kihagyja (a naplóban szól).
  - **„A tálcán csak ezek legyenek”**: bekapcsolva az alapértelmezett tálcaikonok (Edge, Store,
    Fájlkezelő) helyett csak a listád kerül a tálcára – a Fájlkezelőt ilyenkor vedd fel a listába.
  - A Windows a telepítés utáni **első bejelentkezéskor** teszi ki őket (a hivatalos, házirendes
    módon). Utána szabadon átrendezheted, leveheted vagy újakat tehetsz ki.
- **VS Code:** a telepítendő bővítmények. **„Bővítmények beolvasása erről a gépről”** a mostani
  VS Code-od bővítményeit tölti be (bepipálva); alul kézzel is felvehetsz azonosítót
  (`kiado.nev`, pl. `ms-python.python`). Kell hozzá, hogy a VS Code be legyen pipálva a programok között.
- **Rendszer:**
  - **Gépnév** (üres = a Windows véletlen nevet ad).
  - **Energiaséma és alvás:** a séma (Végső teljesítmény / Nagy teljesítmény / Kiegyensúlyozott /
    nem változtat) és a kijelző kikapcsolása, alvó állapot percben, hálózatról és akkuról külön
    (0 = soha). Pontosan ezt állítja be, a gép típusától függetlenül. Az **„Asztali gép”** és a
    **„Laptop”** gomb csak kitölti a mezőket, utána bármit átírhatsz.
  - **Kijelző frissítési frekvenciája (laptop):** bekapcsolva töltőről és akkuról más Hz-et állít
    (pl. 144 / 60). Egy ütemezett feladat (`WinSetup-RefreshRate`) bejelentkezéskor, a töltő be- vagy
    kihúzásakor és ébredéskor átállítja az elsődleges kijelzőt; ha a kijelző nem tudja a megadott
    értéket (pl. még nincs fent a videokártya drivere), nem vált. Akku nélküli gépen nem csinál semmit.
    Napló: `%LOCALAPPDATA%\WinSetup\refresh-rate.log`.
  - **Windows Update:** be/ki, kell-e egy kör már a setup elején, és legfeljebb hány kör fusson.
- **Hálózat:**
  - **Otthoni Wi-Fi:** hálózatnév, jelszó, biztonság. A telepítés közben magától csatlakozik
    (a hálózati profil a válaszfájlból kerül be). **„A mostani Wi-Fi adatainak átvétele”** ennek a
    gépnek a csatlakoztatott hálózatát tölti be, jelszóval együtt (rendszergazdaként futtatva).
    A Wi-Fi kártya driverének benne kell lennie a Windowsban (a legtöbb Intel / Realtek / MediaTek
    kártyáé benne van); ha nincs, a telepítő a szokásos módon kér hálózatot.
  - **Tailscale:** auth key (Tailscale admin konzol → Settings → Keys → *Generate auth key*). A
    Tailscale telepítése után a setup `tailscale up --authkey=…` paranccsal csatlakoztatja a gépet
    (alapból *unattended* módban, hogy bejelentkezés nélkül is fusson). További kapcsolók pl.
    `--accept-routes`. A kulcsot sikeres használat után törli a gépről.
- **Egyéb:** Canon nyomtató, Store/Edge levétele a tálcáról, háttérkép (a **Tallózás** gombbal
  egy kép a gépedről – ez a pendrive-ra kerül –, vagy egy kép URL-je), és az **SSH mappa
  (.ssh)**, amit a friss gép felhasználói mappájába (`C:\Users\<fiók>\.ssh`) másol.
- **Saját scriptek:** a `custom` mappa `.ps1` fájljai – kipipálod, melyik fusson, és beállítod a
  futási sorrendet (a fájlnév helyett ez dönt).
- **Git és GitHub:** git név és e-mail (alapból a mostani géped `git config`-jából), GitHub
  felhasználónév (alapból ennek a repónak a tulajdonosa), klónozás módja, célmappa
  (alapból `%USERPROFILE%\repositories`), és a klónozandó repók listája.
  - **„Repóim lekérése a GitHubról”**: ha a gépeden van bejelentkezett `gh` CLI, a privát repóidat
    is listázza; különben a GitHub API-ból a publikusakat. Az új tételek kipipálatlanul jönnek.
  - Alul kézzel is felvehetsz repót: `tulajdonos/repo`, csak a repó neve (a fenti felhasználóé),
    vagy teljes git URL (Enter vagy Hozzáadás).
  - A klónozás a programok és a `.ssh` bemásolása **után** fut. **SSH** módban a `.ssh`
    kulcsaidat használja (privát repókhoz is); a GitHub szerverkulcsait a setup HTTPS-en, a
    GitHub hivatalos `api.github.com/meta` címéről veszi fel a `known_hosts`-ba. **HTTPS** módban
    csak publikus repók működnek (tokent nem teszünk a pendrive-ra).
  - **Jelszavas SSH kulccsal** a klónozás nem fut le (a setup nem áll meg jelszóra várva, hanem
    hibát jelez) – ilyenkor a telepítés után klónozd kézzel.
- **Fiók és ISO:** a helyi rendszergazda neve, jelszava (üres = nincs jelszó, automatikus
  bejelentkezés), hogy megjegyezze-e a jelszavakat (titkosítva), és a Windows 11 ISO (csak a teljes módhoz).
- **Pendrive:** a cél USB-meghajtó (csak USB-k jelennek meg; ha most dugtad be: **Frissítés**).
  Alatta kiírja, hogy a pendrive-on van-e már Windows telepítő, és melyik gomb kell hozzá.

## A beállításaidat megjegyzi

Bezáráskor és a pendrive készítésekor elmenti, amit beállítottál – minden fül tartalmát –, és
legközelebb ezzel nyílik meg. Így egy apró módosításhoz nem kell mindent újra kipipálni.

- Hely: `%APPDATA%\WinSetup\gui-state.json` (a repón kívül).
- A **jelszavakat és kulcsokat** (fiók, Wi-Fi, Tailscale) csak **titkosítva** menti (Windows DPAPI:
  csak a te Windows-fiókod tudja visszafejteni, ezen a gépen), és csak ha a „Fiók és ISO” fülön
  bekapcsolva hagyod. Kikapcsolva nem menti őket, minden alkalommal újra meg kell adni.
- Az **„Alapértékek”** gomb visszaállítja az alapállapotot (a katalógus és a repó `config`
  mappája szerint), és törli az elmentett beállításokat.

## Mi történik a gomb után

Egy külön, rendszergazdai ablak dolgozik:

- **Teljes pendrive:** legenerálja a beállításokat, a törlés előtt még be kell gépelned, hogy
  `IGEN` (biztonsági fék), majd FAT32-re formáz (UEFI boot), rámásolja a Windowst és a beállításokat.
- **Csak beállítások:** legenerálja a beállításokat, és lecseréli a pendrive-on lévő
  `autounattend.xml`-t és `windows-setup` mappát. A pendrive-on **kézzel** végzett módosítások
  ilyenkor elvesznek (a GUI-ban állítsd be, amit szeretnél).

Kész pendrive: dugd be a célgépbe, a boot menüből válaszd az **UEFI: USB**-t. A telepítés
magától végigmegy, majd az első bejelentkezéskor lefut a teljes személyre szabás.

## Amit tudni érdemes

- **Csak USB-meghajtót fogad el**, és a rendszer-/boot-lemezt kizárja – belső lemezt nem lehet
  véletlenül letörölni vele.
- **> 32 GB pendrive:** a telepítő FAT32-t igényel, amit a Windows max 32 GB-ig formáz. Nagyobb
  sticken egy 32 GB-os partíció készül (a Windowsnak bőven elég), a többi szabadon marad.
- **Jelszavak és kulcsok a pendrive-on:** a fiók jelszava és a Wi-Fi jelszó az
  `autounattend.xml`-ben, a Tailscale kulcs a `windows-setup\config\tailscale-authkey.txt`-ben
  **olvasható formában** van (máshogy a telepítő nem tudná használni), ezért a kész pendrive-ot kezeld
  bizalmasan. A repóba semmi nem kerül belőlük, és a builder az ideiglenes profilfájlt beolvasás
  után azonnal törli. A friss gépen a Wi-Fi profilfájlt a telepítő a beolvasás után törli, a
  Tailscale kulcsot a setup sikeres csatlakozás után (addig csak a rendszergazdák olvashatják).
  Tailscale-hez érdemes egyszer használatos vagy rövid lejáratú kulcsot generálni.
- **SSH kulcsok:** a kiválasztott `.ssh` mappa titkosítatlanul kerül a pendrive-ra, majd a friss
  gépen a `C:\Users\<fiók>\.ssh`-ba, ahol a setup szigorítja a jogosultságait (az OpenSSH ezt
  megköveteli). A repóba semmi nem kerül belőle (a `userfiles/` gitignore-olt).
- **A Windows nyelve** az ISO-ból jön (nálad magyar). Az Office nyelvét külön választod.
- **Kézzel is szerkesztheted** a kész pendrive-on a fájlokat (`autounattend.xml`,
  `windows-setup\config\*`, `windows-setup\custom\*`) – de a következő „Csak beállítások
  frissítése” felülírja őket.

## Hogyan tesztelhető gyorsan (pendrive nélkül)

A **„Teszt Hyper-V-ben”** gomb pontosan azt a személyre szabást teszteli, ami a pendrive-ra
kerülne (fiók, gépnév, Wi-Fi, Tailscale, Windows beállítások, indítópult stb.): a `WinSetup-test`
VM-et üres lemezre állítja vissza (ha még nincs, létrehozza), és elindítja. A VM ablakában a
„Press any key to boot from CD or DVD” feliratnál nyomj meg egy billentyűt. A naplókat utána a
`tools\Get-HyperVTestLogs.ps1` másolja ki. Részletek: [autounattend.md](autounattend.md).

- A VM-ben nincs Wi-Fi kártya, ezért ott a Wi-Fi profil bekerül, de nem használja (a VM kábeles
  hálózaton netezik).
- Ha Tailscale kulcsot adtál meg, a teszt VM is csatlakozik a tailnetedhez – teszthez ephemeral
  kulcsot érdemes használni, vagy utána töröld a gépet az admin konzolban.
- A `tools\Start-HyperVTest.ps1` kézzel, kapcsoló nélkül futtatva a repó alapbeállításaival
  (`config\setup.psd1` + a gyökérben lévő `autounattend.xml`) tesztel.
