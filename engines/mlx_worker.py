"""Движок MLX: Qwen3-TTS (клон, подбор голоса по описанию) и VoxCPM2 (клон с подачей / эмоцией).

  HF_HUB_OFFLINE=1 nice -n 10 ~/озвучка/models/env-mlx/bin/python -I ~/озвучка/studio/engines/mlx_worker.py
Модели из кэша HF ($HF_HUB_CACHE, приложение ставит ~/озвучка/models/hf; только чтение), окружение models/env-mlx. Держит в памяти не больше двух моделей.

op "qwen":   {"ref", "ref_text" (пусто = голос по образцу без текста), "text", "lang": "russian"|"english", "takes", "seed", "out_dir"}
op "design": {"instruct": описание голоса и подачи, "text", "lang": "Russian"|"English", "takes", "seed", "out_dir"}
op "vox":    {"ref", "text", "instruct": подача / эмоция по-английски, "takes", "seed", "out_dir", "level": true — громкость}
  У vox события progress {pct}: оценка по шагам генерации.
Каждый дубль: <out_dir>/<name>_<k>.wav, событие take {path, sr, sec, seed}.
"""
import re
import sys
from collections import OrderedDict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import log, serve  # noqa: E402

REPOS = {
    "qwen": "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-bf16",
    "design": "mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16",
    "vox": "mlx-community/VoxCPM2-8bit",
}
KEEP = 2
CHARS_PER_SEC = 14.0      # средняя скорость речи для оценки процента
VOX_STEPS_PER_SEC = 6.25  # шагов VoxCPM2 на секунду звука (замер)


def level(a, target_db=-20.0, peak_db=-1.0):
    """громкость по громким кадрам (как polish.level, без librosa) и потолок пика"""
    import numpy as np
    f = 2048
    n = len(a) // f
    if n < 2:
        return a
    rms = np.sqrt((a[: n * f].reshape(n, f) ** 2).mean(axis=1) + 1e-12)
    loud = np.sort(rms)[n // 2:]
    g = 10 ** (target_db / 20) / max(1e-6, float(loud.mean()))
    peak = float(np.abs(a).max() * g)
    if peak > 10 ** (peak_db / 20):
        g *= 10 ** (peak_db / 20) / peak
    return (a * g).astype(np.float32)


def main():
    import mlx.core as mx
    import numpy as np
    from mlx_audio.audio_io import write
    from mlx_audio.tts.utils import load_model

    cache = OrderedDict()

    def get(kind):
        if kind in cache:
            cache.move_to_end(kind)
            return cache[kind]
        while len(cache) >= KEEP:
            old, _ = cache.popitem(last=False)
            log("выгружаем", old)
            mx.clear_cache()
        log("грузим", REPOS[kind])
        cache[kind] = load_model(REPOS[kind])
        return cache[kind]

    def run(kind, job, out, call):
        m = get(kind)
        sr = getattr(m, "sample_rate", 24000)
        od = Path(job["out_dir"])
        od.mkdir(parents=True, exist_ok=True)
        n = int(job.get("takes", 3))
        # процент для VoxCPM2: шаги генерации против ожидаемых по длине текста (оценка, до 95 %)
        dec = getattr(m, "feat_decoder", None) if kind == "vox" else None
        if dec is not None and not hasattr(dec, "_orig_sample"):
            dec._orig_sample = dec.sample
        for k in range(1, n + 1):
            seed = int(job.get("seed", 0)) + k
            mx.random.seed(seed)
            if dec is not None:
                expect = max(8.0, len(job["text"]) / CHARS_PER_SEC * VOX_STEPS_PER_SEC)
                cnt, last = [0], [-1.0]

                def counted(*a, _k=k, **kw):
                    cnt[0] += 1
                    p = ((_k - 1) + min(0.95, cnt[0] / expect)) / n
                    if p - last[0] >= 0.01:
                        last[0] = p
                        out(event="progress", pct=round(p, 3))
                    return dec._orig_sample(*a, **kw)

                dec.sample = counted
            try:
                a = np.concatenate([np.array(r.audio, dtype=np.float32).ravel() for r in call(m)])
            finally:
                if dec is not None:
                    dec.sample = dec._orig_sample
            if dec is not None:
                log("vox steps", cnt[0], "sec", round(len(a) / sr, 2))
            if job.get("level"):
                a = level(a)
            mx.clear_cache()
            p = od / f"{job.get('name', kind)}_{k}.wav"
            write(str(p), a, sr)
            out(event="take", k=k, path=str(p), sr=sr, sec=round(len(a) / sr, 2), seed=seed, engine=kind, text=job["text"])
            out(event="progress", pct=round(k / n, 3))

    def qwen(job, out):
        kw = dict(text=job["text"], lang_code=job.get("lang", "russian"), ref_audio=job["ref"])
        if job.get("ref_text"):
            kw["ref_text"] = job["ref_text"]
        run("qwen", job, out, lambda m: m.generate(**kw))

    def design(job, out):
        run("design", job, out, lambda m: m.generate_voice_design(text=job["text"], language=job.get("lang", "Russian"),
                                                                instruct=job["instruct"]))

    def vox(job, out):
        # «*слово*» — выделить: слово заглавными (кроме коротких, их прочтет по буквам) и просьба в описании подачи
        words = re.findall(r"\*([^*]+)\*", job["text"])
        text = re.sub(r"\*([^*]+)\*", lambda m: m.group(1).upper() if len(m.group(1)) > 2 else m.group(1), job["text"])
        instruct = ", ".join(x for x in [job.get("instruct"), ("stress the words " + ", ".join(f'"{w}"' for w in words)) if words else None] if x)
        kw = dict(text=text, ref_audio=job["ref"])
        if instruct:
            kw["instruct"] = instruct
        run("vox", job, out, lambda m: m.generate(**kw))

    serve({"qwen": qwen, "design": design, "vox": vox}, engine="mlx")


if __name__ == "__main__":
    main()
