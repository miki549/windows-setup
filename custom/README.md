# custom/ – saját lépések

Az ide tett `.ps1` fájlokat a setup **legutolsó lépésként** futtatja: minden más (programok,
Office, beállítások, Git, a kézi telepítők) után, közvetlenül az összefoglaló és az újraindítás előtt. A sorrendet kétféleképp adhatod meg:

- **Grafikus konfigurátorral** (`tools\Build-WinSetupUSB.ps1`, „Saját scriptek” fül): ott
  kipipálod, melyik fusson, és átrendezed a sorrendet. Ilyenkor a config `CustomScripts.Order`
  listája dönt, nem a fájlnév.
- **Kézzel / fájlnév szerint:** ha nincs `Order` a configban, minden `.ps1` fut, **fájlnév
  szerinti ABC sorrendben**. Ezért érdemes számmal kezdeni őket:

```
custom/
  10-git-config.ps1
  20-valami-mas.ps1
```

Kiindulásnak van egy sablon: **`00-sajat-parancs.ps1.example`**. Nevezd át `.ps1`-re, és írd
bele a parancsodat. (A `.ps1.example` szándékosan nem fut, amíg át nem nevezed.)

Szabályok:

- Mindegyik **külön PowerShell folyamatban**, rendszergazdaként fut. Egy `exit` a scriptben
  így nem állítja le a setupot.
- A futás akkor számít sikeresnek, ha a script **0-s kilépési kóddal** ér véget. Hibánál
  használj `exit 1`-et vagy `throw`-t. A hiba bekerül az összefoglalóba, és a következő
  futtatáskor a lépés újra lefut.
- A sikeresen lefutott scriptet a setup megjegyzi (`state.json`), újrafuttatáskor kihagyja.
  Ha mégis újra kell futtatni: `setup.ps1 -Reset`, vagy töröld a `"step:Custom: <fájlnév>"`
  sort a `%ProgramData%\WinSetup\state.json`-ból.
- Alapesetben a scriptnek **felügyelet nélkül** kell lefutnia. Ha viszont szándékosan egy
  interaktív programot indítasz (amit végig kell kattintani/kilépni belőle), az is működik:
  a setup megvárja, amíg a folyamat véget ér, és csak utána megy tovább. Ez a lépés minden
  más után, de az újraindítás előtt fut.
- Munkakönyvtárként ez a mappa van beállítva, így a mellé tett fájlokat relatív úttal is eléred.
- Ha a repó publikus, az ide tett fájlok is publikusak.

Példa (`10-git-config.ps1`):

```powershell
$git = "$env:ProgramFiles\Git\cmd\git.exe"
if (-not (Test-Path $git)) { Write-Error 'Git nincs telepitve'; exit 1 }
& $git config --system init.defaultBranch main
& $git config --system core.autocrlf true
exit 0
```
