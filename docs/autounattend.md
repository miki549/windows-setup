# Teljesen automatikus telepítés pendrive-ról (autounattend.xml)

Ha a Windows telepítő pendrive gyökerében van egy `autounattend.xml`, a Windows Setup abból veszi a
válaszokat. Ezt a https://schneegans.de/windows/unattend-generator/ oldalon érdemes elkészíteni:
a legenerált XML később visszatölthető a generátorba, így szerkeszthető marad.

## Ajánlott beállítások a generátorban

| Rész | Beállítás |
|---|---|
| Region and language | Megjelenítési nyelv: magyar (vagy angol, ahogy szereted). Billentyűzet: Hungarian. Hely: Hungary. Időzóna: (UTC+01:00) Budapest. |
| Setup settings | Ha a gép nem felel meg a Win11 követelményeknek: bypass requirements. Kiadás: a licencednek megfelelő (Pro/Home). |
| Partitioning | **Interactive**, ha több lemez van a gépben. Ez az egyetlen kattintás, amit érdemes megtartani, mert az automatikus particionálás a rossz lemezt is letörölheti. Egylemezes gépen jöhet az automatikus GPT. |
| User accounts | Helyi rendszergazda fiók a saját neveddel. Első bejelentkezés: **automatikusan** ezzel a fiókkal, hogy a FirstLogon script jelszó nélkül elinduljon. |
| Wi-Fi | Ha nincs kábel: add meg az SSID-t és a jelszót, különben a setup nem ér el internetet. |
| Bloatware / tweaks | **Hagyd üresen.** Ezt a Win11Debloat intézi, a beállításokat egy helyen érdemes tartani. |
| Custom scripts → *Scripts to run when the first user logs on* (FirstLogon), `.ps1` | Másold be a repó **`bootstrap.ps1`** fájljának teljes tartalmát. |

A legenerált fájlt mentsd a telepítő pendrive gyökerébe `autounattend.xml` néven.

### Kézi kiegészítés: BitLocker automatikus titkosítás tiltása

Helyi fiókkal a Windows 11 telepítéskor magától bekapcsolja az eszköztitkosítást, de a helyreállítási
kulcsot nem menti sehova (csak Microsoft-fiókba tudná). Ez utólag már késő, ezért a válaszfájl
`Specialize.ps1` részébe (a `net.exe accounts ...` blokk után) kézzel bekerült ez a blokk.
**Ha újragenerálod az XML-t, tedd vissza:**

```
	{
		reg.exe add "HKLM\SYSTEM\CurrentControlSet\Control\BitLocker" /v "PreventDeviceEncryption" /t REG_DWORD /d 1 /f;
	};
```

### Kézi kiegészítés: a Start menü ne nyíljon ki az első bejelentkezéskor

A Windows 11 az első bejelentkezéskor magától kinyitja a Start menüt. A `StartShownOnUpgrade` érték
az alapértelmezett felhasználói profilban ezt kikapcsolja; a konfigurátor sablonjában
(`config\autounattend.template.xml`) a BitLocker blokk után van. **Ha újragenerálod az XML-t, tedd vissza:**

```
	{
		reg.exe load "HKU\DefaultUser" "C:\Users\Default\NTUSER.DAT";
		reg.exe add "HKU\DefaultUser\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" /v "StartShownOnUpgrade" /t REG_DWORD /d 1 /f;
		reg.exe unload "HKU\DefaultUser";
	};
```

### A konfigurátor sablonja (`config\autounattend.template.xml`)

A grafikus konfigurátor nem a generált XML-t, hanem ezt a sablont tölti ki. Ha újragenerálod
az XML-t, a sablonba ezeket a helykitöltőket tedd vissza:

| Helykitöltő | Hol | Mire cseréli |
|---|---|---|
| `{{ACCOUNT_NAME}}` | `<Name>` és `<Username>` | a fiók neve |
| `{{ACCOUNT_PASSWORD}}` | a két jelszó `<Value>` | a jelszó |
| `{{COMPUTER_NAME}}` | specialize, `Microsoft-Windows-Shell-Setup` → `<ComputerName>` | a gépnév, vagy `*` (véletlen) |
| `{{WIFI_FILE}}` | a `Specialize.ps1` `<File>` elem elé | a Wi-Fi profil (`Wifi.xml`) `<File>` eleme, vagy semmi |
| `{{WIFI_SPECIALIZE}}` | a `Specialize.ps1` `$scripts` tömbjének végén | a profilt `netsh wlan add profile`-lal betöltő, majd a fájlt törlő blokk, vagy semmi |

## Honnan veszi a setupot?

A `bootstrap.ps1` két forrást keres, ebben a sorrendben:

1. **Pendrive:** ha bármelyik meghajtón van `windows-setup\setup.ps1`, azt használja. Ekkor
   internet nélkül is megvan a script, de a letöltésekhez továbbra is kell net.
2. **GitHub:** különben letölti a `$Repo` / `$Ref` paraméterben megadott repót
   (a bootstrap elején írd át a saját repódra). Privát repóhoz token kellene, ezért vagy
   legyen publikus, vagy használd a pendrive-os módot.

## Figyelem

- Ha a fiókhoz jelszót adsz meg, az az XML-ben gyakorlatilag olvasható formában van. Ezért ha
  az `autounattend.xml`-t verziózod, csak privát helyen tárold.
- Első bejelentkezéskor a generátor egy ablakban folyamatjelzőt mutat („Do not close this window”), a setup
  pedig **külön ablakban, színes naplóval** indul. Ez a végén nyitva marad (összefoglaló), és 60 mp múlva
  újraindul a gép. Ha a bootstrap hibát kap (pl. nem tud letölteni), a naplóját megnyitja a Jegyzettömbben.
- Az első bejelentkezés után a setup magától fut. Ha közben újraindul a gép, a következő
  bejelentkezéskor folytatja. A végén újraindít, és a Windows frissítéseket egy
  SYSTEM-ként futó ütemezett feladat telepíti a háttérben, bejelentkezés nélkül is.

## Tesztelés Hyper-V-ben (ajánlott)

Ha a gépeden a WSL2, a Docker vagy a Memóriaintegritás miatt fut a Windows hipervizora, a VirtualBox
lassú, „native API” módba kapcsol, és a VM időnként beakad. A Hyper-V ilyenkor natív sebességgel fut.

Rendszergazdai PowerShellben, a repó mappájában:

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Start-HyperVTest.ps1
```

1. **Első alkalommal** bekapcsolja a Hyper-V-t, és kéri, hogy indítsd újra a gépet. Utána futtasd újra.
2. Újraépíti a teszt ISO-t a helyi fájlokból.
3. Létrehozza a `WinSetup-test` VM-et: 2. generáció (UEFI), Secure Boot, TPM 2.0, 4 mag, 4 GB RAM,
   50 GB lemez, internet a „Default Switch”-en át, és készít egy `0 - Ures` ellenőrzőpontot.
   **Ha már létezik, visszaállítja az üres állapotra**, így minden futtatás tiszta telepítés.
4. Megnyitja a VM ablakát, és elindítja. **Kattints az ablakba, és nyomj meg egy billentyűt** a
   „Press any key to boot from CD or DVD” feliratnál (ha lemaradtál: Művelet → Alaphelyzetbe állítás).

A teszt után a naplók (a VM-ben semmit nem kell csinálni hozzá):

```powershell
powershell -ExecutionPolicy Bypass -File .\tools\Get-HyperVTestLogs.ps1
```

Ez leállítja a VM-et, a lemezét csak olvashatóan csatolja, és a naplókat a `_local\vmlogs\<időpont>`
mappába másolja.

## Tesztelés VirtualBoxban

1. `.\tools\New-TestIso.ps1 -UnattendXml <az autounattend.xml útvonala>` → `WinSetup-test.iso`
   (rajta az `autounattend.xml` és a helyi `windows-setup` mappa, így GitHub nélkül teszteled a változtatásaidat).
2. Új VM a Windows 11 ISO-val, **„Skip Unattended Installation” bepipálva** (különben a VirtualBox a saját válaszfájlját használja).
3. Beállítások → Storage → a SATA vezérlőhöz egy második optikai meghajtó → `WinSetup-test.iso`.
4. Indításkor kattints a VM ablakába, és nyomj meg egy billentyűt a „Press any key to boot from CD or DVD” üzenetnél.

A `-UnattendOnly` kapcsolóval csak az `autounattend.xml` kerül az ISO-ra. Ilyenkor a bootstrap a GitHubról tölt,
így a GitHubos módot is ki lehet próbálni.
