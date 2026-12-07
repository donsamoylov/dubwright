"""Студия для Claude: дубли по ID.

Дубль — папка studio/library/<ID>/ (префикс ID — проект, например OBS-0012): take.wav и meta.json
(персонаж, по какой записи сделан, когда). Пишет их приложение Dubwright.app.

  python3 -I ~/озвучка/studio/tools/studio.py show OBS-0012      все про дубль и путь к файлу
  python3 -I ~/озвучка/studio/tools/studio.py path OBS-0012      только путь к take.wav
  python3 -I ~/озвучка/studio/tools/studio.py list [-p observer] [-v hale] [-n 20]
  python3 -I ~/озвучка/studio/tools/studio.py voices             персонажи и образцы
"""
import argparse
import json
import sys
from pathlib import Path

ST = Path.home() / "озвучка/studio"
LIB = ST / "library"


def metas():
    for p in sorted(LIB.glob("*-*/meta.json")):
        try:
            yield json.loads(p.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            pass


def one(tid):
    p = LIB / tid.upper() / "meta.json"
    if not p.exists():
        sys.exit(f"нет дубля {tid}")
    return json.loads(p.read_text(encoding="utf-8"))


def line(m):
    src = Path(m["recording"]).name if m.get("recording") else (m.get("markup") or "")[:50]
    return f"{m['id']:<9} {m.get('voiceName', ''):<12} дубль {m.get('take', 1)}  {m.get('sec', 0):>5.2f}с  {m.get('created', '')[:16]}  {src}"


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("show"); s.add_argument("id")
    s = sub.add_parser("path"); s.add_argument("id")
    s = sub.add_parser("list")
    s.add_argument("-p", "--project"); s.add_argument("-v", "--voice"); s.add_argument("-n", type=int, default=30)
    sub.add_parser("voices")
    a = ap.parse_args()

    if a.cmd == "show":
        m = one(a.id)
        m["file"] = str(LIB / m["id"] / "take.wav")
        print(json.dumps(m, ensure_ascii=False, indent=1))
    elif a.cmd == "path":
        print(LIB / one(a.id)["id"] / "take.wav")
    elif a.cmd == "list":
        ms = [m for m in metas() if (not a.project or m.get("project") == a.project)
              and (not a.voice or a.voice.lower() in (m.get("voice", "") + " " + m.get("voiceName", "")).lower())]
        ms.sort(key=lambda m: m.get("created", ""), reverse=True)
        for m in ms[:a.n]:
            print(line(m))
        print(f"всего {len(ms)}")
    elif a.cmd == "voices":
        reg = json.loads((ST / "voices.json").read_text(encoding="utf-8"))
        for v in reg["voices"]:
            sample = (v["refs"].get("ru") or v["refs"].get("en") or {}).get("wav", "")
            print(f"{v['id']:<24} {v['name']:<12} {v.get('prompt') or v.get('about', '')[:50]:<50} {Path(sample).name}")
    else:
        ap.print_help()


if __name__ == "__main__":
    main()
