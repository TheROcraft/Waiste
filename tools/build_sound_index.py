#!/usr/bin/env python3
"""Erzeugt sounds/index.json mit Dauer, Kanaelen und Problemen jeder WAV-Datei.

Wird von der GitHub Action (.github/workflows/sound-index.yml) bei jedem Push in sounds/, bei neuen
Releases und stuendlich ausgefuehrt. Enthaelt auch die WAV-Dateien an GitHub-Releases (grosse Dateien).
Waiste Surround liest diese Datei ueber raw.githubusercontent.com - das hat kein Anfrage-Limit wie die
GitHub-API (60/Stunde pro Server-IP). Die Action selbst darf die API mit ihrem Token oft genug fragen.
"""
import json
import os
import struct
import sys
import urllib.request

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sounds")


def inspect(path):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        head = f.read(65536)
    return inspect_head(head, size)


def inspect_head(head, size):
    info = {"problem": None}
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
            fmt = list(struct.unpack("<HHIIHH", head[pos + 8:pos + 24]))
            if fmt[0] == 0xFFFE and csize >= 40:
                fmt[0] = struct.unpack("<H", head[pos + 32:pos + 34])[0]  # Subformat (PCM/Float)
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
    # Andere Abtastraten und Bittiefen rechnet die App beim Abspielen um
    if audio_format == 1 and bits not in (8, 16, 24, 32):
        info["problem"] = f"{bits} Bit werden nicht unterstuetzt"
    elif audio_format == 3 and bits not in (32, 64):
        info["problem"] = f"Float mit {bits} Bit wird nicht unterstuetzt"
    elif audio_format not in (1, 3):
        info["problem"] = "Komprimiert - als PCM-WAV speichern (tools/convert.sh)"
    elif not 4000 <= rate <= 384000:
        info["problem"] = f"Abtastrate {rate} Hz?"
    elif channels not in (1, 2, 3, 4, 5, 6, 8):
        info["problem"] = f"{channels} Kanaele werden nicht unterstuetzt"
    else:
        info["duration"] = round(data_size / (channels * bits // 8) / rate, 2)
    return info


def api_get(url, token):
    req = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json", "User-Agent": "waiste-sound-index"})
    if token:
        req.add_header("Authorization", "Bearer " + token)
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def release_sounds():
    """WAV-Dateien an Releases (nicht Entwuerfe). Den WAV-Kopf per Range-Anfrage lesen."""
    repo = os.environ.get("GITHUB_REPOSITORY")
    if not repo:
        return []
    token = os.environ.get("GITHUB_TOKEN")
    try:
        releases = api_get(f"https://api.github.com/repos/{repo}/releases?per_page=100", token)
    except Exception as e:  # noqa: BLE001
        print(f"Releases nicht ladbar: {e}", file=sys.stderr)
        raise SystemExit(1)  # lieber nichts committen als Release-Sounds aus der Liste werfen
    out, seen = [], set()
    for rel in releases:
        if rel.get("draft"):
            continue
        for a in rel.get("assets", []):
            name = a.get("name", "")
            if not name.lower().endswith(".wav") or name in seen:
                continue
            seen.add(name)
            url = a["browser_download_url"]
            entry = {"file": name, "name": os.path.splitext(name)[0].replace(".", " ").replace("_", " "),
                     "size": a.get("size"), "url": url}
            try:
                req = urllib.request.Request(url, headers={"Range": "bytes=0-65535", "User-Agent": "waiste-sound-index"})
                with urllib.request.urlopen(req, timeout=60) as r:
                    head = r.read(65536)
                entry.update(inspect_head(head, a.get("size") or len(head)))
            except Exception as e:  # noqa: BLE001
                entry["problem"] = f"Kopf nicht lesbar: {e}"
            if entry.get("problem") is None:
                entry.pop("problem", None)
            out.append(entry)
    return sorted(out, key=lambda e: e["name"].lower())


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
    sounds += release_sounds()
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
