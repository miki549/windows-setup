# Pendrive készítése grafikusan

Ez a legegyszerűbb út: egy ablakban összeállítod, mi legyen a gépen, és a rendszer elkészíti a
kész, bootolható, személyre szabott Windows 11 telepítő pendrive-ot. Nem kell scriptet szerkesztened.

## Mi kell hozzá

- Egy **Windows 11 ISO** (pl. a Microsoft oldaláról). A konfigurátor a Letöltések mappából
  automatikusan megtalálja a legújabb `Win11*.iso`-t, de tallózni is tudsz.
- Egy **pendrive, amire ráfér a Windows** (kb. 6 GB, tehát egy 7+ GB-os stick elég). **Minden adata törlődni fog róla.** A konfigurátor a tényleges méret alapján ellenőrzi, hogy elfér-e.
- **Rendszergazdai** PowerShell (a formázáshoz kell).

## Lépések

1. A repó mappájában, rendszergazdai PowerShellben:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\tools\Build-WinSetupUSB.ps1
   ```

2. Az ablak fülei:
   - **Programok:** kategóriánként kipipálható lista. Az alapból bepipáltak a szokásos készleted;
     bármit ki- vagy bevehetsz. Új programot a `config\catalog.psd1`-be felvéve fog megjelenni itt.
   - **Office:** be/ki, verzió (termék), nyelvek (magyar/angol) és appok (Word, Excel...).
   - **Egyéb:** Canon nyomtató kell-e, Store/Edge levétele a tálcáról, háttérkép URL, és az
     **SSH mappa (.ssh)**, amit a friss gép felhasználói mappájába (`C:\Users\<fiók>\.ssh`)
     másol. Alapból a saját `.ssh`-dat ajánlja fel; tallózhatsz másikat.
   - **Saját scriptek:** a `custom` mappa `.ps1` fájljai – kipipálod, melyik fusson, és
     beállítod a futási sorrendet (a fájlnév helyett ez dönt).
   - **Fiók és ISO:** a helyi rendszergazda neve, jelszava (üres = nincs jelszó, automatikus
     bejelentkezés), és a Windows 11 ISO útvonala.
   - **Pendrive:** a cél USB-meghajtó (csak USB-k jelennek meg). Ha most dugtad be: **Frissítés**.

3. **Pendrive készítése** gomb. Megerősítés után egy külön (szintén rendszergazdai) ablak:
   - legenerálja a beállításokat (programlista, `office.xml`, `autounattend.xml`),
   - **letörli** a pendrive-ot, FAT32-re formázza (UEFI boot),
   - rámásolja a Windowst (a nagy `install.wim`-et `install.swm`-ekre vágva, hogy elférjen FAT32-n),
   - rámásolja az `autounattend.xml`-t és a `windows-setup` mappát.
   A letörlés előtt még egyszer be kell gépelned, hogy `IGEN` – ez a biztonsági fék.

4. Kész. Dugd be a célgépbe, a boot menüből válaszd az **UEFI: USB**-t. A telepítés innen magától
   végigmegy, majd az első bejelentkezéskor lefut a teljes személyre szabás.

## Amit tudni érdemes

- **Csak USB-meghajtót fogad el**, és a rendszer-/boot-lemezt kizárja – belső lemezt nem lehet
  véletlenül letörölni vele.
- **> 32 GB pendrive:** a telepítő FAT32-t igényel, amit a Windows max 32 GB-ig formáz. Nagyobb
  sticken a rendszer egy 32 GB-os partíciót készít (a Windowsnak bőven elég), a többi szabadon marad.
- **Jelszó:** ha megadsz jelszót, az az `autounattend.xml`-ben a pendrive-on gyakorlatilag
  olvasható formában van. Ezért a kész pendrive-ot kezeld úgy, mint egy jelszót tartalmazó eszközt.
  (A repóba semmilyen jelszó nem kerül: a sablon csak helykitöltőt tartalmaz.)
- **SSH kulcsok:** a kiválasztott `.ssh` mappa a pendrive-ra kerül (titkosítatlanul), majd a friss
  gépen a `C:\Users\<fiók>\.ssh`-ba másolódik, és a setup szigorítja a jogosultságait (csak a
  felhasználó férhet hozzá, az OpenSSH ezt megköveteli). A pendrive-ot ezért kezeld bizalmasan. A
  repóba semmi nem kerül belőle (a `userfiles/` gitignore-olt).
- **A Windows nyelve** az ISO-ból jön (nálad magyar). Az Office nyelvét külön választod.
- Az egész ugyanazt a `windows-setup` motort teszi a pendrive-ra, amit a B) és C) út is használ,
  csak a beállításokat a GUI állítja össze helyetted.

## Hogyan tesztelhető gyorsan (pendrive nélkül)

A pendrive-os út a Hyper-V teszttel ellenőrizhető a leggyorsabban (lásd
[autounattend.md](autounattend.md)); a `tools\New-TestIso.ps1` + Hyper-V ugyanazt a payloadot futtatja.
