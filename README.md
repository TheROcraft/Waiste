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
  - **Lautstärke** pro Gruppe, **Position** per Pfeilen, **Test** (Piepton), Speaker aus der Gruppe nehmen, Gruppe löschen.
  - **Spielt:** *Einer* (Standard: nur der mittlere Speaker des Stapels spielt) oder *Alle*.
    Mehrere gleiche Speaker auf einem Feld klingen sonst verwaschen (Phasen, zu laut) und
    verbrauchen Minecrafts Audio-Streams (ohne Mod maximal 8 gleichzeitig).
- Rechtsklick auf eine Gruppe oder einen Speaker = Testton.
- Der ganze Raum ist immer sichtbar; große Räume werden verkleinert dargestellt (ein Feld = mehrere Blöcke).
- **Beim Hören zur orangen Wand schauen** – Minecraft richtet links/rechts nach der Blickrichtung aus.

**Mehr als 8 Speaker** (Client-Mod *Surround Streams*)

- Minecraft spielt fest eingebaut höchstens **8 Streams** gleichzeitig. Jeder spielende Speaker
  braucht einen – auch Minecraft-Musik und Schallplatten. Ab dem 9. bleibt es stumm.
- Die Mod [`mod/dist/surroundstreams-neoforge-1.21.1-1.0.0.jar`](mod/dist/) (NeoForge 1.21.1, nur Client)
  hebt die Grenze auf (Standard 32). In den `mods`-Ordner legen, fertig. Jeder Spieler, der die
  Anlage hören soll, braucht sie selbst; auf den Server gehört sie nicht (schadet aber nicht).
- Einstellung: `config/surroundstreams.properties` → `streams=32` (8–128). Im Log steht beim Start
  `[surroundstreams] Audio-Streams: 32`.
- Verträgt sich mit *Create: Sound of Steam*. **Nicht** zusammen mit RSLS (*Raise Sound Limit
  Simplified*) benutzen: RSLS und Sound of Steam stürzen zusammen beim Start ab, und RSLS hebt die
  8-Stream-Grenze sowieso nicht an. Quellcode und Bauanleitung: [`mod/`](mod/).

**Sounds** (Tab *Sounds*)

- Zeigt alle WAV-Dateien aus dem Ordner [`sounds/`](sounds/) dieses Repos, aus den **GitHub-Releases**
  des Repos (für große Dateien bis 2 GB, siehe [sounds/README.md](sounds/README.md)), lokale Dateien
  (`/sounds/*.wav`, Disketten) und eigene URLs (`+URL`).
- Die Liste kommt aus `sounds/index.json` (hält eine GitHub Action aktuell) – ohne GitHub-API-Limit.
  **Neu** fragt zusätzlich die GitHub-API nach ganz frischen Uploads (max. 60 Anfragen/Stunde pro
  Server-IP).
- Klick = abspielen, `+` = an die Warteschlange hängen, Rechtsklick = Menü.
- Unten: zurück, Play/Pause, vor, Stop, Fortschritt (anklicken = spulen), Lautstärke.
  Leertaste = Play/Pause.

**Optionen:** Raumgröße (Breite × Länge in Blöcken), wo vorne ist, Hörer in die Mitte,
Bass-Trennung, Stereo-Upmix, Abstand ausgleichen, Reichweite der Speaker, Lautstärke,
alle Speaker testen, Autostart, Bildschirm an/aus, Updates.

**EQ** (Tab *EQ*): 5 Bänder je −12 bis +12 dB – Tiefbass (70 Hz), Bass (200 Hz), Mitten (1 kHz),
Präsenz (3,5 kHz), Höhen (10 kHz). Balken anklicken, Mausrad oder `-`/`+`; Voreinstellungen *Flach*, *Bass+*,
*Bass++*, *Kino*, *Sprache*, *Hell*.

**Lautstärke bis 300 %** (unten in der Leiste, im EQ-Tab oder in den Optionen): Über 100 % verstärkt Waiste
selbst und ein **Limiter** regelt Spitzen sanft herunter, statt sie abzuschneiden – lauter ohne Kratzen.
Die Zahl wird dann orange. EQ-Anhebungen senken das Signal nur noch um die Hälfte ab, den Rest fängt
ebenfalls der Limiter.

EQ und Boost rechnen in Lua auf jedem Sample und brauchen Rechenzeit – jedes aktive Band kostet extra,
bei 7.1 achtmal so viel wie bei Mono. Der EQ-Tab zeigt die **Last** an. Wird es zu viel (über 45 %),
pausiert die App den EQ für diesen Track automatisch, statt dass Ton, Bildschirm und Bedienung hängen.
Tipp: für mehr Bass lieber den *Sub-Pegel* hochdrehen – das rechnet die Mod selbst, kostet nichts.

**Fehler:** Die Leiste unten zeigt Fehler nur gekürzt. Die vollständige Meldung steht in
`/waiste/data/surround.log` (am Computer: `edit /waiste/data/surround.log`).

**Streaming:** Dateien aus dem Repo/Releases werden in Stücken geladen, bis zu 4 parallel und ~15 s im
Voraus. Vor dem Start wird kurz gepuffert; nach einem Aussetzer einmal richtig. Die Meldung zeigt dann
die gemessene Download-Geschwindigkeit (7.1 braucht ~750 KB/s, 5.1 ~560 KB/s, Stereo ~190 KB/s).
Für richtig viel Bass zusätzlich einen Speaker als *Subwoofer* einstellen. **Sub-Pegel** (0 bis +12 dB,
Standard +6 dB) macht nur die Subwoofer lauter – mit Bass-Trennung spielt nur noch der Sub den Bass statt
aller Speaker, ohne Anhebung fehlt sonst Bass.

**Bildschirm:** Ein *Full-Res Screen* oder *LED Panel* (CC: Infrastructure) im Netzwerk zeigt den Raum
live: welche Speaker gerade spielen (Pegel-Ringe), welcher Speaker getestet wird und aus welcher Richtung
der Ton beim Hörer kommt. Die Darstellung passt sich jeder Bildschirmgröße an; mehrere Bildschirme gehen.
Auf einen Speaker auf dem Bildschirm tippen = Testton.

Wie die Kanäle verteilt werden: Eine Stereo-Datei spielt vorne links/rechts; der Center bekommt eine
Mischung aus beiden (−3 dB), der Subwoofer den Bass. Hinten/Seite bekommen mit *Stereo-Upmix: Raum* nur den
Raumanteil (L−R, links und rechts gleich gepolt), damit der Ton vorne bleibt; *Kopie* spielt dort dasselbe wie vorne, *Aus* lässt sie still.
Bei *Raum* und *Kopie* spielen hinten/Seite 15 ms später – wie bei echten Surround-Decodern: der Ton bleibt
klar vorne und verschmiert nicht.

**Klang verbessern (in Minecraft):**
- Einstellungen → Musik & Geräusche: *Schallplatten/Notenblöcke* auf 100 % (die Speaker laufen darüber),
  *Musik* aus (belegt einen der ~8 Audio-Streams).
- *Richtungsabhängiger Ton* (Directional Audio) mit Kopfhörern ausprobieren – an und aus vergleichen.
- Server-Admin: in `serverconfig/ccinfra-server.toml` (Welt-Ordner) unter `[advancedSpeaker]`
  `bitrate = 96000` auf `192000`–`256000` erhöhen (Standard 96 kbit/s pro Speaker, Maximum 256000).
- Hörer nicht direkt neben einen Speaker stellen; 2–3 Blöcke Abstand zu allen klingt gleichmäßiger.
- Manche Stereo→7.1-Umwandlungen machen hinten rechts zum exakten Gegenteil von hinten links. Die
  beiden Speaker löschen sich dann beim Hörer teilweise aus (klingt hohl, „wie niedrige Bitrate“).
  Die App erkennt das und korrigiert es automatisch (Meldung „Hinten gegenphasig … korrigiert“).
- Übersteuerte Dateien (Spitzen bei 100 %) klingen verzerrt – beim Umwandeln etwas leiser machen,
  z.B. `ffmpeg -i in.wav -af volume=-3dB …`.
5.1- und 7.1-Dateien werden kanalgenau verteilt. *Abstand ausgleichen* macht nahe Speaker leiser,
damit alle gleich laut beim Hörer ankommen.

## Sounds hochladen

Siehe [`sounds/README.md`](sounds/README.md). Kurz: **WAV**, am besten 48000 Hz / 16 Bit. Andere
WAVs (44,1 kHz, 24 Bit, Float, Mono, Stereo …) rechnet die App beim Abspielen um. Umwandeln mit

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
