#!/usr/bin/env bash
# Wandelt beliebige Audio-/Videodateien in das Format um, das Waiste Surround abspielt:
# WAV, 48000 Hz, 16 Bit PCM. Die Kanalanzahl bleibt erhalten (Stereo, 5.1, 7.1 ...).
#
#   tools/convert.sh song.mp3                -> sounds/song.wav
#   tools/convert.sh film.mkv                -> sounds/film.wav (z.B. 5.1)
#   tools/convert.sh song.mp3 --stereo       -> erzwingt 2 Kanaele (kleinere Datei)
#   tools/convert.sh song.flac --51          -> erzwingt 5.1 (6 Kanaele)
#
# Braucht ffmpeg. GitHub erlaubt beim Hochladen im Browser max. 25 MB pro Datei,
# per git max. 100 MB. Stereo-WAV braucht ca. 11 MB pro Minute, 5.1 ca. 34 MB pro Minute.
set -euo pipefail

if [ $# -lt 1 ]; then
  sed -n '2,12p' "$0"
  exit 1
fi

in="$1"; shift
channels=()
case "${1:-}" in
  --mono)   channels=(-ac 1) ;;
  --stereo) channels=(-ac 2) ;;
  --quad)   channels=(-ac 4) ;;
  --51)     channels=(-ac 6) ;;
  --71)     channels=(-ac 8) ;;
  "") ;;
  *) echo "Unbekannte Option: $1" >&2; exit 1 ;;
esac

dir="$(cd "$(dirname "$0")/.." && pwd)/sounds"
name="$(basename "${in%.*}")"
out="$dir/$name.wav"

ffmpeg -hide_banner -y -i "$in" -vn -ar 48000 -c:a pcm_s16le "${channels[@]}" -rf64 never "$out"

size=$(stat -c %s "$out" 2>/dev/null || stat -f %z "$out")
echo "Fertig: $out ($((size / 1024 / 1024)) MB)"
if [ "$size" -gt $((100 * 1024 * 1024)) ]; then
  echo "WARNUNG: groesser als 100 MB - GitHub nimmt die Datei so nicht an (kuerzen, --stereo oder Git LFS)." >&2
elif [ "$size" -gt $((25 * 1024 * 1024)) ]; then
  echo "Hinweis: groesser als 25 MB - im Browser nicht hochladbar, per git push geht es."
fi
