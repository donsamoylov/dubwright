"""Движок ESpeech-TTS-1 (F5-TTS, русский с «+» перед ударной гласной): текст голосом персонажа.

  HF_HUB_OFFLINE=1 HF_HUB_CACHE=~/озвучка/models/hf nice -n 10 ~/озвучка/models/env-f5/bin/python -I ~/озвучка/studio/engines/esp_worker.py
Веса: $DUBWRIGHT_ESPEECH или ~/озвучка/models/espeech_sft256k (Apache-2.0); вокодер charactr/vocos-mel-24khz из кэша HF.

op "tts": {"ref": wav образца, "ref_text": текст образца с «+», "text": текст с «+», "seed": int,
           "speed": 1.0, "pad": 0.3, "ref_wav": образец для доводки (по умолчанию ref), "out_dir", "name"}
  Один дубль за задание. Длинный текст режется на куски (как у F5), у каждого своя длина:
  формула F5 по образцу + pad (без запаса F5 обрывает последнее слово).
  События: progress {pct 0..1} по шагам диффузии, take {path, sr, sec, seed}.
  «*слово*» идет обычным словом: заглавными модель коверкает слова, второй проход Seed-VC давал писк,
  поэтому выделения интонацией в русском нет (в приложении его и не предлагаем).
  Доводка: polish.tidy (срез гула, громкость, края), окраску под образец не подгоняем.
"""
import os
import re
import sys
import threading
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import log, serve  # noqa: E402
import polish  # noqa: E402

MODELS = Path(os.environ.get("DUBWRIGHT_ESPEECH") or Path.home() / "озвучка/models/espeech_sft256k")
CKPT, VOCAB = MODELS / "espeech_tts_256k.pt", MODELS / "vocab.txt"
MODEL_CFG = dict(dim=1024, depth=22, heads=16, ff_mult=2, text_dim=512, conv_layers=4)
NFE = 48
CFG = 2.0  # насколько строго модель следует тексту (у F5 по умолчанию 2)


def prompt(text):
    """разметка приложения → текст для модели: «*слово*» идет обычным словом.
    Заглавные ESpeech читает как аббревиатуру и коверкает слово («КАК» → «ка-а-ка», длинные тоже),
    а другого способа выделить слово без порчи звука у модели нет, поэтому в русском выделения нет."""
    return re.sub(r"\*([^*]+)\*", r"\1", text)


def main():
    import numpy as np
    import soundfile as sf
    import torch
    from f5_tts.infer.utils_infer import chunk_text, infer_process, load_model, load_vocoder, preprocess_ref_audio_text
    from f5_tts.model import DiT
    import torchaudio

    # torchaudio >= 2.9 reads audio through torchcodec, which needs FFmpeg libraries that a plain Mac lacks
    # ("Could not load libtorchcodec"). F5 only reads WAV, so read it with soundfile.
    def load_wav(path, *a, **kw):
        d, sr = sf.read(str(path), dtype="float32", always_2d=True)
        return torch.from_numpy(np.ascontiguousarray(d.T)), sr
    torchaudio.load = load_wav

    log("loading ESpeech")
    model = load_model(DiT, MODEL_CFG, str(CKPT), vocab_file=str(VOCAB))
    vocoder = load_vocoder()
    refs = {}

    # процент: каждый шаг диффузии — один вызов трансформера
    steps = {"n": 0, "total": 1, "cb": None}
    lock = threading.Lock()
    tf = model.transformer
    orig = tf.forward

    def counted(*a, **kw):
        with lock:
            steps["n"] += 1
            cb = steps["cb"]
            if cb:
                cb(min(0.97, 0.02 + 0.95 * steps["n"] / steps["total"]))
        return orig(*a, **kw)

    tf.forward = counted

    def tts(job, out):
        key = (job["ref"], job["ref_text"])
        if key not in refs:
            rp, rt = preprocess_ref_audio_text(job["ref"], job["ref_text"], show_info=lambda *a: None)
            refs[key] = (rp, rt, sf.info(rp).duration)
        rp, rt, rdur = refs[key]
        speed = float(job.get("speed") or 1.0)
        pad = float(job.get("pad", 0.3))
        rate = rdur / max(1, len(rt.encode("utf-8")))  # секунд на байт текста образца
        max_chars = int(len(rt.encode("utf-8")) / rdur * (22 - rdur) * speed)
        parts = chunk_text(prompt(job["text"]), max_chars=max(40, max_chars))
        last = {"p": -1.0}

        def report(p):
            if p - last["p"] >= 0.01:
                last["p"] = p
                out(event="progress", pct=round(p, 3))

        with lock:
            steps.update(n=0, total=NFE * len(parts), cb=report)
        seed = int(job.get("seed", 0)) + 1
        torch.manual_seed(seed)
        waves, sr = [], 24000
        try:
            for part in parts:
                fix = rdur + rate * len(part.encode("utf-8")) / speed + pad
                w, sr, _ = infer_process(rp, rt, part, model, vocoder, cross_fade_duration=0.15, nfe_step=NFE,
                                         cfg_strength=float(job.get("cfg", CFG)),
                                         speed=speed, fix_duration=fix, show_info=lambda *a: None, progress=None)
                waves.append(np.asarray(w, dtype=np.float32))
                waves.append(np.zeros(int(sr * 0.12), dtype=np.float32))
        finally:
            with lock:
                steps["cb"] = None
        y = np.concatenate(waves[:-1]) if len(waves) > 1 else waves[0]
        y = polish.tidy(y, sr)
        od = Path(job["out_dir"])
        od.mkdir(parents=True, exist_ok=True)
        p = od / f"{job.get('name', 'esp')}_1.wav"
        sf.write(p, y, sr)
        out(event="progress", pct=1.0)
        out(event="take", k=1, path=str(p), sr=sr, sec=round(len(y) / sr, 2), seed=seed, engine="espeech",
            text=job["text"])

    serve({"tts": tts}, engine="espeech")


if __name__ == "__main__":
    main()
