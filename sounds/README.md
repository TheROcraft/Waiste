# Sounds

Hier kommen die Sounds für **Waiste Surround** rein. Jede `.wav`-Datei in diesem Ordner taucht
automatisch in der App (Tab *Sounds*) auf. Der Dateiname ohne `.wav` ist der Titel.

## Format

- **WAV** (unkomprimiert). Am besten **48000 Hz, 16 Bit** – das ist das Format der Advanced Speaker.
- Andere WAVs gehen auch: 44100 Hz, 96000 Hz usw., 8/16/24/32 Bit oder Float. Die App rechnet sie
  beim Abspielen auf 48000 Hz / 16 Bit um. Das kostet etwas Rechenzeit (Stereo mit 44,1 kHz ≈ 7%
  eines Computers) – bei vielen Speakern oder 5.1/7.1 lieber vorher umwandeln.
- 1 (Mono), 2 (Stereo), 4 (Quad), 6 (5.1) oder 8 (7.1) Kanäle
  - Mono: alle Speaker spielen dasselbe
  - Stereo: links/rechts; Center und Subwoofer bekommen eine Mischung aus beiden
  - 5.1 / 7.1: jeder Kanal geht genau an seine Speaker-Gruppe

Umwandeln (braucht [ffmpeg](https://ffmpeg.org)):

```
tools/convert.sh song.mp3            # -> sounds/song.wav
tools/convert.sh film.mkv            # 5.1 bleibt 5.1
tools/convert.sh song.flac --stereo  # auf 2 Kanäle runter (kleinere Datei)
```

oder direkt: `ffmpeg -i song.mp3 -ar 48000 -c:a pcm_s16le song.wav`

## Größe

WAV ist unkomprimiert: Stereo ≈ 11 MB pro Minute, 5.1 ≈ 34 MB pro Minute.

- Im Browser hochladen: max. **25 MB** pro Datei (≈ 2 Minuten Stereo)
- Per `git push`: max. **100 MB** pro Datei (≈ 9 Minuten Stereo)
- **Größer (bis 2 GB): als GitHub-Release hochladen** – siehe unten. Das ist der beste Weg für große Dateien.
- Git LFS geht auch (die App erkennt LFS-Dateien), aber GitHub erlaubt kostenlos nur 1 GB Download pro Monat.

### Große Dateien über ein Release

1. Im Repo rechts auf **Releases** → **Draft a new release** (bzw. ein bestehendes Release → *Edit*).
2. Tag z.B. `sounds` eintragen (*Create new tag*), Titel egal.
3. Die `.wav`-Dateien unten in *Attach binaries* ziehen und warten, bis der Upload fertig ist.
4. **Publish release** (kein Entwurf – Entwürfe sieht die App nicht).

Nach spätestens einer Stunde (meist sofort) stehen die Dateien in der App in der Liste. Leerzeichen im
Dateinamen macht GitHub zu Punkten, die App zeigt sie wieder als Leerzeichen an.

Die App lädt die Datei in Stücken während sie spielt; die Größe auf dem Computer spielt also
keine Rolle.

## Wie die App die Liste lädt

`index.json` wird von einer GitHub Action automatisch erzeugt (Länge, Kanäle, Fehler) – bei jedem
Upload in `sounds/`, bei jedem Release und stündlich. Nicht von Hand bearbeiten. Die App liest nur
diese Datei; das hat kein Limit.

Die **GitHub-API** erlaubt dagegen nur **60 Anfragen pro Stunde pro IP** – und auf einem
Minecraft-Server teilen sich alle Computer (oft auch andere Server beim Hoster) eine IP. Deshalb
fragt die App die API nur, wenn man im Tab *Sounds* auf **Neu** klickt (um ganz frische Uploads
sofort zu sehen). Ist das Limit erreicht, zeigt die App, wann es wieder geht – abspielen klappt
trotzdem.

Falls die Action nicht läuft: Repo → *Settings → Actions → General → Workflow permissions →
Read and write*.
