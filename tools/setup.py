"""Установка всего, что нужно Dubwright: код Seed-VC, среды Python, модели (по setup/manifest.json).
Все ставится в ~/озвучка/models (и Python от uv тоже), эту папку приложение чистит, когда Dubwright.app удален.

Запускает приложение через setup/install.sh (он же ставит uv, если его нет). Можно и руками:
  ~/озвучка/studio/setup/install.sh check        что есть и чего нет (без сети)
  ~/озвучка/studio/setup/install.sh run          поставить недостающее (качает из сети)
  ~/озвучка/studio/setup/install.sh run --only env-vc,seedvc
  ~/озвучка/studio/setup/install.sh run --dry-run   показать, что будет сделано

Вывод — строки JSON: {"ev": "item"|"stage"|"progress"|"done"|"skip"|"error"|"finished", ...}.
Каждый шаг можно прервать и запустить снова: готовое пропускается, модели докачиваются.
Только стандартная библиотека: скрипт работает до того, как появились среды.
"""
import json
import os
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import zipfile
from pathlib import Path

STUDIO = Path(__file__).resolve().parent.parent
MANIFEST = Path(os.environ.get("DUBWRIGHT_MANIFEST") or STUDIO / "setup" / "manifest.json")  # подмена — для проверки


def ev(**kw):
    print(json.dumps(kw, ensure_ascii=False), flush=True)


def P(s):
    return Path(os.path.expanduser(s))


def items():
    return json.loads(MANIFEST.read_text(encoding="utf-8"))["items"]


def env_python(it):
    for p in [it["path"]] + it.get("alt", []):
        py = P(p) / "bin" / "python"
        if py.exists():
            return py
    return None


def snapshot(it):
    """папка модели в кэше Hugging Face: <cache>/models--org--name/snapshots/<rev> (cache или прежние места alt)"""
    for c in [it["cache"]] + it.get("alt", []):
        d = P(c) / ("models--" + it["repo"].replace("/", "--")) / "snapshots"
        if not d.is_dir():
            continue
        for s in sorted(d.iterdir()):
            files = it.get("files")
            if files and all((s / f).exists() for f in files):
                return s
            if not files and (s / "config.json").exists() and any(s.glob("*.safetensors")):
                return s
    return None


def present(it, by_id):
    k = it["kind"]
    if k == "code":
        return any((P(p) / "inference.py").exists() for p in [it["path"]] + it.get("alt", []))
    if k == "env":
        return env_python(it) is not None
    if "dir" in it:  # обычная папка: все файлы на месте
        return all((P(it["dir"]) / f).exists() for f in it.get("files", []))
    return snapshot(it) is not None


def du_mb(path):
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            try:
                total += os.path.getsize(os.path.join(root, f))
            except OSError:
                pass
    return total / 1e6


def run(cmd, **kw):
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if r.returncode != 0:
        raise RuntimeError(f"{Path(cmd[0]).name}: " + (r.stderr or r.stdout).strip()[-600:])
    return r


def uv():
    for c in [shutil.which("uv"), str(STUDIO / ".tools" / "uv"), str(Path.home() / ".local/bin/uv")]:
        if c and Path(c).exists():
            return c
    raise RuntimeError("uv not found: run setup/install.sh, it installs uv")


# --- шаги ---

def do_code(it):
    dst = P(it["path"])
    if dst.exists() and any(dst.iterdir()):
        raise RuntimeError(f"{dst} exists but has no inference.py: check the folder")
    git = shutil.which("git")
    if git:
        run([git, "clone", "--filter=blob:none", it["url"], str(dst)])
        run([git, "-C", str(dst), "checkout", "--quiet", it["commit"]])
        return
    tmp = dst.parent / (dst.name + ".zip")  # без git: архив нужной версии
    urllib.request.urlretrieve(f'{it["url"]}/archive/{it["commit"]}.zip', tmp)
    with zipfile.ZipFile(tmp) as z:
        z.extractall(dst.parent)
        top = z.namelist()[0].split("/")[0]
    (dst.parent / top).rename(dst)
    tmp.unlink()


def uv_env():
    """Python и кэш uv — тоже в папке моделей, чтобы при удалении приложения ничего не осталось"""
    root = P("~/озвучка/models")
    return dict(os.environ, UV_PYTHON_INSTALL_DIR=str(root / "python"), UV_CACHE_DIR=str(root / ".uv-cache"))


def do_env(it):
    path = P(it["path"])
    path.parent.mkdir(parents=True, exist_ok=True)
    u = uv()
    run([u, "venv", "--python", it["python"], "--managed-python", str(path)], env=uv_env())
    run([u, "pip", "install", "--python", str(path / "bin" / "python"), "-r", str(STUDIO / it["requirements"])], env=uv_env())


DL = """
import sys, json
from huggingface_hub import hf_hub_download, snapshot_download
repo, spec = sys.argv[1], json.loads(sys.argv[2])
where = {k: spec[k] for k in ("cache_dir", "local_dir") if spec.get(k)}
if spec.get("files"):
    for f in spec["files"]:
        hf_hub_download(repo_id=repo, filename=f, **where)
else:
    snapshot_download(repo_id=repo, allow_patterns=spec.get("allow"), ignore_patterns=spec.get("ignore"), **where)
"""


def do_model(it, by_id):
    py = env_python(by_id[it["env"]])
    if py is None:
        raise RuntimeError(f"environment {it['env']} is missing")
    if "dir" in it:  # в обычную папку (ESpeech, RUAccent)
        folder = P(it["dir"])
        folder.mkdir(parents=True, exist_ok=True)
        spec = {"local_dir": str(folder), "files": None if it.get("allow") else it.get("files"),
                "allow": it.get("allow"), "ignore": it.get("ignore")}
    else:
        cache = P(it["cache"])
        cache.mkdir(parents=True, exist_ok=True)
        folder = cache / ("models--" + it["repo"].replace("/", "--"))
        spec = {"cache_dir": str(cache), "files": it.get("files")}
    env = dict(os.environ, HF_HUB_DISABLE_PROGRESS_BARS="1", HF_HUB_OFFLINE="0")
    p = subprocess.Popen([str(py), "-c", DL, it["repo"], json.dumps(spec)],
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)
    stop = threading.Event()

    def watch():
        while not stop.wait(1.0):
            ev(ev="progress", id=it["id"], mb=round(du_mb(folder)), total=it["size_mb"])
    t = threading.Thread(target=watch, daemon=True)
    t.start()
    out, err = p.communicate()
    stop.set()
    if p.returncode != 0:
        raise RuntimeError(err.strip()[-600:])


def main():
    args = sys.argv[1:]
    cmd = args[0] if args else "check"
    dry = "--dry-run" in args
    only = None
    if "--only" in args:
        only = set(args[args.index("--only") + 1].split(","))
    its = items()
    by_id = {i["id"]: i for i in its}
    for it in its:
        page = it.get("url") or (f"https://huggingface.co/{it['repo']}" if it.get("repo") else None)
        ev(ev="item", id=it["id"], title=it["title"], kind=it["kind"], size_mb=it["size_mb"],
           present=present(it, by_id), license=it.get("license"), page=page)
    if cmd == "check":
        ev(ev="finished", missing=[i["id"] for i in its if not present(i, by_id)])
        return
    failed = []
    for it in its:
        if only and it["id"] not in only:
            continue
        if present(it, by_id):
            ev(ev="skip", id=it["id"])
            continue
        if it.get("env") and it["env"] in failed:
            ev(ev="error", id=it["id"], msg=f"environment {it['env']} failed to install")
            failed.append(it["id"])
            continue
        ev(ev="stage", id=it["id"], title=it["title"], size_mb=it["size_mb"])
        if dry:
            continue
        t0 = time.time()
        try:
            {"code": lambda: do_code(it), "env": lambda: do_env(it), "model": lambda: do_model(it, by_id)}[it["kind"]]()
            ev(ev="done", id=it["id"], sec=round(time.time() - t0))
        except Exception as e:  # noqa: BLE001 — шаг упал, остальные пробуем
            failed.append(it["id"])
            ev(ev="error", id=it["id"], msg=str(e))
    cache = P("~/озвучка/models/.uv-cache")
    if not failed and cache.exists():
        shutil.rmtree(cache, ignore_errors=True)  # свой временный кэш установщика
    ev(ev="finished", failed=failed, missing=[i["id"] for i in its if not present(i, by_id)])


if __name__ == "__main__":
    main()
