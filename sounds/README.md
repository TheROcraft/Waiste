# Sounds

Hier kommen die Sounds für **Waiste Surround** rein. Jede `.wav`-Datei in diesem Ordner taucht
automatisch in der App (Tab *Sounds*, Knopf *Neu*) auf. Der Dateiname ohne `.wav` ist der Titel.

## Format

- **WAV**, **48000 Hz**, **16 Bit PCM** (das verlangen die Advanced Speaker)
- 1 (Mono), 2 (Stereo), 4 (Quad), 6 (5.1) oder 8 (7.1) Kanäle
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

In der App im Tab *Sounds* auf **Neu** klicken – die Dateien stehen dann in der Liste. Leerzeichen im
Dateinamen macht GitHub zu Punkten, die App zeigt sie wieder als Leerzeichen an.

Die App lädt die Datei in Stücken während sie spielt; die Größe auf dem Computer spielt also
keine Rolle.

`index.json` wird von einer GitHub Action automatisch erzeugt (Länge, Kanäle, Fehler) – nicht
von Hand bearbeiten. Falls die Action nicht läuft: Repo → *Settings → Actions → General →
Workflow permissions → Read and write*.
