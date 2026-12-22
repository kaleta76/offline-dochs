# Zvuky na kiosku

Kiosk (`/kiosk`) ozvučuje tlačidlá a výsledok priloženia karty. Zvuky vznikajú v prehliadači (Web Audio), nie sú to súbory, nič sa nesťahuje ani neposiela na server.

## Čo sa kedy ozve

| Udalosť                                        | Zvuk                         |
| ---------------------------------------------- | ---------------------------- |
| Ťuknutie na tlačidlo                           | krátke jemné cvaknutie       |
| Karta priložená a rozpoznaná                   | krátke pípnutie              |
| Razenie zapísané („Zaevidované“)               | dva stúpajúce tóny           |
| Neznáma karta, odmietnutie, chyba              | nižší klesajúci tón          |

Zvuk je len pomôcka: chyba zvuku (chýba zvuková karta, zablokované prehrávanie) sa potichu zahodí a razenie nikdy nezdrží ani nepokazí.

## Hlasitosť

V pätičke kiosku je tlačidlo „Zvuk“. Každé ťuknutie prepne potichu → stredne → hlasno → vypnuté → potichu (a zahrá ukážku). Nastavenie sa ukladá len na tomto zariadení (`localStorage`, kľúč `kiosk-sound-v1`), na server sa nič neposiela. Predvolene je „stredne“. Každý, kto stojí pri kiosku, ho môže vypnúť; ak to nechceme, tlačidlo sa dá z obrazovky odstrániť.

Hlasitosť v prehliadači sa násobí s hlasitosťou systému (nižšie).

## Prehliadač: povolenie zvuku bez ťuknutia

Prehliadač štandardne nepustí zvuk, kým sa používateľ nedotkne stránky. Kiosk však ozve aj kartu priloženú bez predchádzajúceho dotyku, preto sa Chromium na kiosku spúšťa s prepínačom:

```
--autoplay-policy=no-user-gesture-required
```

Bez neho sa zvuky ťuknutia na tlačidlo ozývajú, ale prvé pípnutie po štarte (karta bez dotyku) môže mlčať.

## Zvuk v Ubuntu Server (jednorazovo)

Ubuntu Server nemá zvukové služby. Na kiosku, kde hrajú reproduktory monitora cez analógový kábel (zelený konektor miniPC → vstup audio na monitore):

```
sudo apt install -y alsa-utils pipewire pipewire-pulse wireplumber pulseaudio-utils
sudo usermod -aG audio <používateľ kiosku>
sudo reboot
```

Po reštarte, ako používateľ kiosku:

```
wpctl status                              # predvolený výstup: „Built-in Audio Analog Stereo“
wpctl set-mute @DEFAULT_AUDIO_SINK@ 0
wpctl set-volume @DEFAULT_AUDIO_SINK@ 0.7
paplay /usr/share/sounds/alsa/Front_Left.wav
```

Chromium hrá cez rozhranie Pulse, ktoré poskytuje `pipewire-pulse`. Ak je predvoleným výstupom HDMI (karta 0) namiesto analógového výstupu, prepne sa cez `wpctl set-default <id>` (id z `wpctl status`).

## Čo tento návod neoveruje

Skutočné prehrávanie na konkrétnom kiosku a správanie prehliadača bez dotyku sa musí vyskúšať na zariadení; testy v repozitári kontrolujú len to, že sa zvuk vyberie a spustí v správnej chvíli.
