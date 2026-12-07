"""Движок MLX: Qwen3-TTS (клон, подбор голоса по описанию) и VoxCPM2 (клон с подачей / эмоцией).

  HF_HUB_OFFLINE=1 nice -n 10 ~/озвучка/models/env-mlx/bin/python -I ~/озвучка/studio/engines/mlx_worker.py
Модели из кэша HF ($HF_HUB_CACHE, приложение ставит ~/озвучка/models/hf; только чтение), окружение models/env-mlx. Держит в памяти не больше двух моделей.

op "qwen":   {"ref", "ref_text" (пусто = голос по образцу без текста), "text", "lang": "russian"|"english", "takes", "seed", "out_dir"}
op "design": {"instruct": описание голоса и подачи, "text", "lang": "Russian"|"English", "takes", "seed", "out_dir"}
op "vox":    {"ref", "text", "instruct": подача / эмоция по-английски, "takes", "seed", "out_dir"}
Каждый дубль: <out_dir>/<name>_<k>.wav, событие take {path, sr, sec, seed}.
"""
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
        for k in range(1, n + 1):
            seed = int(job.get("seed", 0)) + k
            mx.random.seed(seed)
            a = np.concatenate([np.array(r.audio, dtype=np.float32).ravel() for r in call(m)])
            mx.clear_cache()
            p = od / f"{job.get('name', kind)}_{k}.wav"
            write(str(p), a, sr)
            out(event="take", k=k, path=str(p), sr=sr, sec=round(len(a) / sr, 2), seed=seed, engine=kind, text=job["text"])
            out(event="progress", done=k, total=n)

    def qwen(job, out):
        kw = dict(text=job["text"], lang_code=job.get("lang", "russian"), ref_audio=job["ref"])
        if job.get("ref_text"):
            kw["ref_text"] = job["ref_text"]
        run("qwen", job, out, lambda m: m.generate(**kw))

    def design(job, out):
        run("design", job, out, lambda m: m.generate_voice_design(text=job["text"], language=job.get("lang", "Russian"),
                                                                instruct=job["instruct"]))

    def vox(job, out):
        kw = dict(text=job["text"], ref_audio=job["ref"])
        if job.get("instruct"):
            kw["instruct"] = job["instruct"]
        run("vox", job, out, lambda m: m.generate(**kw))

    serve({"qwen": qwen, "design": design, "vox": vox}, engine="mlx")


if __name__ == "__main__":
    main()
