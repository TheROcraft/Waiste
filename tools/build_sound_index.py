#!/usr/bin/env python3
"""Erzeugt sounds/index.json mit Dauer, Kanaelen und Problemen jeder WAV-Datei.

Wird von der GitHub Action (.github/workflows/sound-index.yml) bei jedem Push in sounds/ ausgefuehrt.
Waiste Surround liest diese Datei, um die Laenge der Sounds anzuzeigen und kaputte Dateien zu markieren.
"""
import json
import os
import struct
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sounds")


def inspect(path):
    info = {"problem": None}
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        head = f.read(65536)
    if head.startswith(b"version https://git-lfs"):
        info["problem"] = None
        info["lfs"] = True
        return info
    if len(head) < 12 or head[0:4] != b"RIFF" or head[8:12] != b"WAVE":
        info["problem"] = "Keine WAV-Datei"
        return info
    pos = 12
    fmt = None
    data_offset = data_size = None
    while pos + 8 <= len(head):
        cid = head[pos:pos + 4]
        csize = struct.unpack("<I", head[pos + 4:pos + 8])[0]
        if cid == b"fmt ":
            fmt = struct.unpack("<HHIIHH", head[pos + 8:pos + 24])
        elif cid == b"data":
            data_offset, data_size = pos + 8, csize
            break
        pos += 8 + csize + (csize % 2)
    if fmt is None or data_offset is None:
        info["problem"] = "WAV-Kopf unvollstaendig"
        return info
    audio_format, channels, rate, _, _, bits = fmt
    if data_size in (0, 0xFFFFFFFF) or data_offset + data_size > size:
        data_size = size - data_offset
    info.update(channels=channels, rate=rate, bits=bits)
    if audio_format not in (1, 0xFFFE):
        info["problem"] = "Nicht unkomprimiert (PCM) - mit tools/convert.sh umwandeln"
    elif rate != 48000:
        info["problem"] = f"{rate} Hz statt 48000 Hz - mit tools/convert.sh umwandeln"
    elif bits != 16:
        info["problem"] = f"{bits} Bit statt 16 Bit - mit tools/convert.sh umwandeln"
    elif channels not in (1, 2, 3, 4, 5, 6, 8):
        info["problem"] = f"{channels} Kanaele werden nicht unterstuetzt"
    else:
        info["duration"] = round(data_size / (channels * 2) / rate, 2)
    return info


def main():
    sounds = []
    for name in sorted(os.listdir(ROOT), key=str.lower):
        path = os.path.join(ROOT, name)
        if not os.path.isfile(path) or not name.lower().endswith(".wav"):
            continue
        entry = {"file": name, "name": os.path.splitext(name)[0], "size": os.path.getsize(path)}
        entry.update(inspect(path))
        if entry.get("problem") is None:
            entry.pop("problem")
        sounds.append(entry)
    out = os.path.join(ROOT, "index.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump({"sounds": sounds}, f, indent=2, ensure_ascii=False)
        f.write("\n")
    print(f"{len(sounds)} Sounds in {out}")
    for s in sounds:
        if "problem" in s:
            print(f"  PROBLEM {s['file']}: {s['problem']}", file=sys.stderr)


if __name__ == "__main__":
    main()
