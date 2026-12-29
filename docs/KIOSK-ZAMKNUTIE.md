# Zamknutie kiosku

Kľúč zariadenia a zoznam kariet sú v profile prehliadača na kiosku. Kto sa k nim dostane, vie raziť za držiteľov kariet. `tools/kiosk/instaluj-kiosk.sh` preto nastaví:

- vlastný účet `kiosk` bez hesla a bez sudo (účet s právami správcu skript odmietne),
- `cage` bez `-s`: konzola sa nedá prepnúť klávesnicou, údržba ide cez SSH,
- politiky Chromia v `/etc/chromium-browser/policies/managed/lab-kiosk.json`: len stránka `/kiosk` na nastavenej adrese, bez vývojárskych nástrojov, sťahovania, tlače, rozšírení a výberu súborov, prístup k čítačke bez otázky.

Aktualizácie systému a prehliadača: `docs/KIOSK-AKTUALIZACIE.md`.

Čo skript nerieši, treba spraviť ručne: počítač a USB porty v uzamknutej skrini, heslo BIOS, štart len z disku. Disk nie je šifrovaný (kiosk má po výpadku prúdu nabehnúť sám), preto ukradnutý kiosk treba hneď zrušiť v Správe.

## Prechod kiosku, ktorý beží pod účtom správcu

Nový účet znamená nový profil, kiosk sa spáruje znova. Karty a PIN-y ostávajú platné.

1. Záloha kiosku. Kiosk musí byť pripojený a v pätičke nesmie byť „Čaká na odoslanie“. Neodoslané razenia by v starom profile ostali.
2. `sudo bash tools/kiosk/instaluj-kiosk.sh` a `sudo reboot`. Na novom kiosku treba pridať `--url https://ADRESA/kiosk`, bez neho sa inštalácia odmietne. Doplnok služby s vlastným `ExecStart` (napr. `zvuk.conf`) skript odloží.
3. Kiosk ukáže párovací kód; správca ho schváli v Správe a starý kiosk zruší.
4. Hlasitosť je nastavenie účtu:
   `sudo -u kiosk XDG_RUNTIME_DIR=/run/user/$(id -u kiosk) wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.7`
5. Skontrolujte kartu, razenie, zvuk a štart po reštarte.
6. Až potom zmažte starý profil Chromia pôvodného účtu (`~/snap/chromium`). Je v ňom kľúč už zrušeného kiosku.

Návrat: `sudo bash tools/kiosk/instaluj-kiosk.sh --odinstaluj` a pôvodná verzia skriptu.

## Skúška s USB klávesnicou

Nesmie sa dať: otvoriť vývojárske nástroje (F12, Ctrl+Shift+I), iná adresa (Ctrl+L, Ctrl+T, Ctrl+N), súbor (Ctrl+O), prepnúť konzolu (Ctrl+Alt+F2). Po zatvorení okna (Ctrl+W, Alt+F4) sa kiosk do niekoľkých sekúnd spustí znova.

## Ukradnutý alebo stratený kiosk

1. Správa → Kiosky a karty → zrušiť kiosk.
2. Skontrolovať razenia z tohto kiosku od chvíle straty a neoprávnené zneplatniť (dopyt nižšie, aplikácia podľa kiosku nefiltruje).
3. Zvážiť výmenu kariet: z odcudzených údajov sa dajú zistiť čísla kariet a karty s jednoduchým číslom napodobniť.

Dopyt len číta. V SQL editore servera zadajte názov kiosku a čas, keď bol naposledy bezpečne na mieste. Hľadá sa podľa **času prijatia na serveri**, lebo čas razenia môže byť zadaný až 14 dní dozadu. Výsledok obsahuje osobné čísla, neposielajte ho do chatu ani e-mailom.

```sql
SELECT p.id, r.sap_id AS osobne_cislo, p.code AS kod, p.direction AS smer,
       p.client_time AT TIME ZONE 'Europe/Bratislava' AS cas_razenia,
       p.server_time AT TIME ZONE 'Europe/Bratislava' AS prijate_na_serveri,
       p.voided_at IS NOT NULL AS zneplatnene
  FROM public.punches p
  JOIN public.kiosks k ON k.id = p.kiosk_id
  JOIN public.profiles r ON r.id = p.user_id
 WHERE k.label = 'NAZOV KIOSKU'
   AND p.server_time >= timestamp '2026-12-28 18:00' AT TIME ZONE 'Europe/Bratislava'
 ORDER BY p.server_time, p.id;
```
