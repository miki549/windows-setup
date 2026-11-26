# custom/ – saját lépések

Az ide tett `.ps1` fájlokat a setup a programok, a nyomtató, az Office és az energiaséma
után futtatja, **fájlnév szerinti ABC sorrendben**. Ezért érdemes számmal kezdeni őket:

```
custom/
  10-git-config.ps1
  20-valami-mas.ps1
```

Szabályok:

- Mindegyik **külön PowerShell folyamatban**, rendszergazdaként fut. Egy `exit` a scriptben
  így nem állítja le a setupot.
- A futás akkor számít sikeresnek, ha a script **0-s kilépési kóddal** ér véget. Hibánál
  használj `exit 1`-et vagy `throw`-t. A hiba bekerül az összefoglalóba, és a következő
  futtatáskor a lépés újra lefut.
- A sikeresen lefutott scriptet a setup megjegyzi (`state.json`), újrafuttatáskor kihagyja.
  Ha mégis újra kell futtatni: `setup.ps1 -Reset`, vagy töröld a `"step:Custom: <fájlnév>"`
  sort a `%ProgramData%\WinSetup\state.json`-ból.
- A scriptnek **felügyelet nélkül** kell lefutnia: ha bemenetre vár (menü, `Read-Host`,
  "Press any key"), a setup ott megáll.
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
