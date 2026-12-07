"""Движок ударений для русского текста: RUAccent + общий словарь ~/озвучка/stress_dict.json.

  nice -n 10 ~/озвучка/models/env-f5/bin/python -I ~/озвучка/studio/engines/accent_worker.py
Модели RUAccent: $DUBWRIGHT_RUACCENT или ~/озвучка/models/ruaccent (ruaccent/accentuator, Apache-2.0).

op "accent": {"text"} → событие accent {"tokens": [...], "marked": текст с «+»}
  Ударение ставит RUAccent (с омографами и «ё»), словарь поверх: у обычного слова с одной формой
  в словаре берется она (это и правки владельца); у омографа решает RUAccent по смыслу, слово помечается. tokens: {"t": кусок как есть} или
  {"w": слово с «+», "src": "dict" | "model" | "one", "homo": true, если слово омограф}.
op "learn": {"form": "з+амок"} → правка в словарь (тот же формат, что у tools/stress.py):
  форма уже есть — ничего; у омографа форма дописывается; у обычного слова заменяет прежнюю.
"""
import json
import os
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import log, serve  # noqa: E402

WORKDIR = Path(os.environ.get("DUBWRIGHT_RUACCENT") or Path.home() / "озвучка/models/ruaccent")
DICT = Path(os.environ.get("DUBWRIGHT_STRESS_DICT") or Path.home() / "озвучка/stress_dict.json")
ACUTE = "́"
VOW = "аеёиоуыэюя"
WORD = re.compile(r"[А-Яа-яЁё+́]+(?:-[А-Яа-яЁё+́]+)*")


def key(w):
    return w.replace("+", "").replace(ACUTE, "").lower().replace("ё", "е").strip("-")


def vowels(w):
    return sum(c in VOW for c in w.lower())


def load_dict():
    if DICT.exists():
        return json.loads(DICT.read_text(encoding="utf-8"))
    return {"_about": "Ударения проекта «озвучка»: слово → формы с «+». Правит tools/stress.py и Dubwright.",
            "words": {}, "manual": []}


def save_dict(d):
    d["words"] = dict(sorted(d["words"].items()))
    tmp = DICT.with_suffix(".tmp")
    tmp.write_text(json.dumps(d, ensure_ascii=False, indent=1), encoding="utf-8")
    tmp.replace(DICT)


def norm_form(w):
    """форма строчными с одним «+» перед гласной (или с «ё» без «+»), иначе None"""
    w = w.strip("-").lower().replace(ACUTE, "").replace("+ё", "ё")
    if w.count("+") == 1 and w.index("+") < len(w) - 1 and w[w.index("+") + 1] in VOW:
        return w
    if "+" not in w and "ё" in w:
        return w
    return None


def apply(word, form):
    """наложить форму словаря на слово текста с сохранением регистра; «е» → «ё», где нужно"""
    plain = word.replace("+", "")
    out, i = [], 0
    for ch in form:
        if ch == "+":
            out.append("+")
            continue
        if i >= len(plain):
            return word
        o = plain[i]
        out.append(("Ё" if o.isupper() else "ё") if ch == "ё" else o)
        i += 1
    return "".join(out) if i == len(plain) else word


def main():
    from ruaccent import RUAccent

    log("loading RUAccent")
    acc = RUAccent()
    acc.load(omograph_model_size="turbo3.1", use_dictionary=True, workdir=str(WORKDIR))
    homographs = set(acc.omographs)

    def accent(job, out):
        d = load_dict()["words"]
        text = job["text"]
        marked = acc.process_all(text) if text.strip() else text
        tokens, pos = [], 0
        for m in WORD.finditer(marked):
            if m.start() > pos:
                tokens.append({"t": marked[pos:m.start()]})
            w = m.group(0)
            k = key(w)
            src, homo = "model", k in homographs
            forms = d.get(k) or []
            if vowels(w) < 2 and "ё" not in w.lower():
                src = "one"
            elif homo or len(forms) > 1:
                homo = True  # омограф: ударение по смыслу решает RUAccent, словарь не навязывает одну форму
                if norm_form(w) in forms:
                    src = "dict"
            elif len(forms) == 1:
                w = apply(w, forms[0])
                src = "dict"
            tokens.append({"w": w, "src": src, "homo": homo})
            pos = m.end()
        if pos < len(marked):
            tokens.append({"t": marked[pos:]})
        out(event="accent", tokens=tokens, marked="".join(x.get("w", x.get("t", "")) for x in tokens))

    def learn(job, out):
        form = norm_form(job["form"])
        if form is None or (vowels(form) < 2 and "ё" not in form):
            out(event="learned", changed=False)
            return
        d = load_dict()
        k = key(form)
        forms = d["words"].get(k) or []
        changed = form not in forms
        if changed:
            # обычное слово: форма заменяет прежнюю; омограф: обе формы остаются, выбор — по тексту
            d["words"][k] = forms + [form] if (k in homographs or len(forms) > 1) else [form]
            if k not in d.setdefault("manual", []):
                d["manual"].append(k)
            save_dict(d)
        out(event="learned", changed=changed, forms=d["words"][k])

    serve({"accent": accent, "learn": learn}, engine="accent")


if __name__ == "__main__":
    main()
