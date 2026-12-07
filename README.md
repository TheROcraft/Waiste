# Waiste

Programme für ComputerCraft (CC: Tweaked), die man per URL installiert und danach direkt in der
Oberfläche aktualisiert. Das erste Programm ist **Surround**: ein Surround-System mit den
**Advanced Speakern** der Mod *CC: Infrastructure* (`ccinfra`).

## Installation

Auf einem **Advanced Computer** (Farbe + Maus) eingeben:

```
wget run https://raw.githubusercontent.com/TheROcraft/Waiste/main/install.lua
```

Der Installer fragt, welche Apps installiert werden sollen (Enter = alle) und ob die App beim
Hochfahren automatisch starten soll. Danach:

| Befehl            | Was passiert                       |
|-------------------|------------------------------------|
| `waiste`          | Menü mit allen installierten Apps  |
| `waiste surround` | Surround starten                   |
| `waiste update`   | Alles aktualisieren (ohne Menü)    |

Den Installer braucht man nur **einmal**. Updates gibt es in der App unter
**Optionen → Updates suchen → Aktualisieren** (oben rechts erscheint auch ein `↑Update`-Knopf).

Anderer Branch (zum Testen): `wget run <url> <branch>` – der Branch wird gemerkt und auch für
Updates benutzt.

## Surround

**Voraussetzungen**

- Minecraft 1.21.1, NeoForge, CC: Tweaked, CC: Infrastructure
- Advanced Speaker per Netzwerkkabel + Wired Modem (oder ccinfra-Netzwerk) mit dem Computer verbunden
- Die Advanced Speaker brauchen Strom (PoE/Power Supply der Mod), sonst meldet die App `No power`

**Raum** (Tab *Raum*)

- Links stehen alle Speaker im Netzwerk. Platzierte Speaker zeigen ihren Kanal (`FL`, `FR`, `C`, `SW`, ...).
- Speaker anklicken, dann ein Feld im Raum anklicken – oder direkt in den Raum ziehen.
- **Gruppen:** einen weiteren Speaker auf dasselbe Feld setzen. So spielen z.B. 4 Speaker
  übereinander in der Wand zusammen denselben Kanal. Gruppen haben gelbe Schrift im Raster
  und ein `º` in der Liste.
- `☻` ist der Hörer (ziehbar), der Pfeil zeigt nach vorne. Die vordere Wand ist orange.
- Gruppe anklicken → Einstellungen links:
  - **Kanal:** *Auto* (aus der Position zum Hörer berechnet) oder fest: Vorne links/rechts,
    Center, Subwoofer (LFE), Seite links/rechts, Hinten links/rechts, Mono.
  - **Frequenz:** *Vollbereich*, *Subwoofer* (nur Bass < 120 Hz) oder *Hochtöner* (nur > 120 Hz).
    Ein Speaker auf *Subwoofer* bekommt automatisch den Bass-Kanal. Ist *Bass-Trennung* an
    (Optionen), spielen alle anderen Speaker automatisch nur noch > 120 Hz, sobald es einen Sub gibt.
  - **Lautstärke** pro Gruppe, **Test** (Piepton), Speaker aus der Gruppe nehmen, Gruppe löschen.
- Rechtsklick auf eine Gruppe oder einen Speaker = Testton. Pfeiltasten/Mausrad scrollen große Räume.

**Sounds** (Tab *Sounds*)

- Zeigt alle WAV-Dateien aus dem Ordner [`sounds/`](sounds/) dieses Repos, lokale Dateien
  (`/sounds/*.wav`, Disketten) und eigene URLs (`+URL`).
- Klick = abspielen, `+` = an die Warteschlange hängen, Rechtsklick = Menü.
- Unten: zurück, Play/Pause, vor, Stop, Fortschritt (anklicken = spulen), Lautstärke.
  Leertaste = Play/Pause.

**Optionen:** Raumgröße (Breite × Länge in Blöcken), wo vorne ist, Hörer in die Mitte,
Bass-Trennung, Reichweite der Speaker, Lautstärke, alle Speaker testen, Autostart, Updates.

Wie die Kanäle verteilt werden: Eine Stereo-Datei spielt links/rechts; Center und Subwoofer
bekommen dann eine Mischung aus beiden, Seiten-/Rücklautsprecher die passende Seite.
5.1- und 7.1-Dateien werden kanalgenau verteilt.

## Sounds hochladen

Siehe [`sounds/README.md`](sounds/README.md). Kurz: **WAV, 48000 Hz, 16 Bit**. Umwandeln mit

```
tools/convert.sh mein-song.mp3
```

## Für Entwickler: Aufbau & neue Programme

```
install.lua                  Installer (lädt nur den Updater und ruft ihn auf)
manifest.json                Welche Apps es gibt, Versionen und Dateien
waiste/                      Wird 1:1 nach /waiste/ auf den Computer kopiert
  launcher.lua               Menü + Start der Apps ("waiste ...")
  core/updater.lua           Installieren/Aktualisieren aus dem Repo
  core/ui.lua                UI-Bausteine (Buttons, Menüs, Eingaben, Umlaute)
  core/store.lua             Einstellungen als JSON unter /waiste/data/
  apps/surround/...          Die Surround-App
sounds/                      Sounds für Surround (+ automatisch erzeugte index.json)
tools/                       convert.sh (ffmpeg), build_sound_index.py
.github/workflows/           Action, die sounds/index.json aktuell hält
```

**Neue App hinzufügen**

1. Ordner `waiste/apps/<id>/` mit `main.lua` anlegen. Module lädt man mit
   `require "core.ui"`, `require "apps.<id>.irgendwas"` usw.
2. In `manifest.json` unter `apps` eintragen: `name`, `version`, `description`, `main`, `files`.
3. `main.lua` darf `"restart"` zurückgeben – dann lädt der Launcher die App neu (z.B. nach einem Update).

**Updates ausrollen:** Dateien ändern und in `manifest.json` die `version` der App (bzw. von
`core`) erhöhen. Ohne neue Versionsnummer sehen die Computer kein Update („Neu laden“ in den
Optionen lädt trotzdem alles neu).
