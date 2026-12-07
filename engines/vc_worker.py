"""Движок Seed-VC: перенос голоса. Слова, интонация и паузы — из исходной записи, тембр — из образца.

  HF_HUB_OFFLINE=1 nice -n 10 ~/озвучка/models/env-vc/bin/python -I ~/озвучка/studio/engines/vc_worker.py
Код и веса Seed-VC: $DUBWRIGHT_SEED_VC или ~/озвучка/models/seed-vc (GPL-3.0, только чтение), модель 44,1 кГц с высотой исходника (f0).
На Mac: высота в float32 (MPS без float64), BigVGAN на процессоре (на MPS падает).

op "vc": {"source": wav, "ref": образец голоса, "steps": 50, "cfg": CFG, "auto_f0": true, "shift": 0 (полутоны),
          "clean": true, "takes": 1, "seed": int, "out_dir"}
  auto_f0: рисунок интонации из записи (где вверх, где вниз, ударные места), средняя высота и размах — персонажа.
  clean: запись готовится до переноса (гул, тишина по краям, громкость), высота очищается от хрипа,
         а голос доводится после (окраска по образцу без металла и шипа, ровная громкость) — см. polish.py.
"""
import argparse
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import log, serve  # noqa: E402
import polish  # noqa: E402

# код и веса Seed-VC: путь дает приложение (общая папка моделей ~/озвучка/models), иначе прежнее место
SEED_VC = Path(os.environ.get("DUBWRIGHT_SEED_VC") or next(
    (p for p in [Path.home() / "озвучка/models/seed-vc", Path.home() / "озвучка/seed-vc"] if p.exists()),
    Path.home() / "озвучка/models/seed-vc"))
CFG = 0.7  # сила образца в диффузии
EMPH_STRETCH = 1.15   # выделенное слово длиннее
EMPH_SEMITONES = 2.5  # и выше (интонационный акцент)
EMPH_DB = 2.5         # и громче


def convert(I, models, s_np, r_np, steps, cfg, auto_f0, shift, seed, prog=None, f0_edit=None):
    """Тело inference.main() Seed-VC без записи файла; вход и выход — моно 44,1 кГц (numpy)."""
    import numpy as np
    import torch
    import torchaudio
    model, semantic_fn, f0_fn, vocoder_fn, campplus_model, mel_fn, mel_fn_args = models
    dev = I.device
    sr = mel_fn_args["sampling_rate"]
    hop = 512
    max_context_window = sr // hop * 30
    ov_f = 16
    ov_w = ov_f * hop
    torch.manual_seed(seed)
    s = torch.tensor(s_np).unsqueeze(0).float().to(dev)
    r = torch.tensor(r_np[:sr * 25]).unsqueeze(0).float().to(dev)
    s16 = torchaudio.functional.resample(s, sr, 16000)
    r16 = torchaudio.functional.resample(r, sr, 16000)
    S_alt, S_ori = semantic_fn(s16), semantic_fn(r16)
    mel, mel2 = mel_fn(s.float()), mel_fn(r.float())
    tl = torch.LongTensor([mel.size(2)]).to(dev)
    tl2 = torch.LongTensor([mel2.size(2)]).to(dev)
    feat2 = torchaudio.compliance.kaldi.fbank(r16, num_mel_bins=80, dither=0, sample_frequency=16000)
    style2 = campplus_model((feat2 - feat2.mean(dim=0, keepdim=True)).unsqueeze(0))
    fo = f0_fn(r16[0], thred=0.03)
    fa = f0_fn(s16[0], thred=0.03)
    F0_ori = torch.from_numpy(fo).float().to(dev)[None]
    # рисунок из записи (очищенный от хрипа), высота и размах персонажа
    f0n = polish.map_f0(fa, fo, s16[0].detach().cpu().numpy()) if auto_f0 else fa.copy()
    if f0_edit is not None:
        f0n = f0_edit(np.asarray(f0n, dtype=np.float32), len(fa) / (s16.size(-1) / 16000))  # (кривая, кадров в секунду)
    f0 = torch.from_numpy(np.asarray(f0n, dtype=np.float32)).to(dev)[None]
    if shift:
        f0[f0 > 1] = I.adjust_f0_semitones(f0[f0 > 1], shift)
    cond = model.length_regulator(S_alt, ylens=tl, n_quantizers=3, f0=f0)[0]
    prompt = model.length_regulator(S_ori, ylens=tl2, n_quantizers=3, f0=F0_ori)[0]
    win = max_context_window - mel2.size(2)
    done, chunks, prev = 0, [], None
    # процент: шаги диффузии Seed-VC (tqdm внутри cfm.inference) по всем кускам
    import modules.flow_matching as fm
    n_chunks = max(1, -(-cond.size(1) // max(1, win - ov_f)))
    seen = [0]
    orig_tqdm = fm.tqdm

    def counting(it, *a, **kw):
        for x in it:
            seen[0] += 1
            if prog:
                prog(0.1 + 0.85 * min(1.0, seen[0] / (n_chunks * max(1, steps))))
            yield x

    fm.tqdm = counting
    if prog:
        prog(0.1)
    while done < cond.size(1):
        cc = cond[:, done:done + win]
        last = done + win >= cond.size(1)
        cat = torch.cat([prompt, cc], dim=1)
        vt = model.cfm.inference(cat, torch.LongTensor([cat.size(1)]).to(dev), mel2, style2, None, steps,
                                 inference_cfg_rate=cfg)[:, :, mel2.size(-1):]
        w = vocoder_fn(vt.float().cpu()).squeeze()[None, :]
        if prev is None and last:
            chunks.append(w[0].cpu().numpy())
            fm.tqdm = orig_tqdm
            break
        if prev is None:
            chunks.append(w[0, :-ov_w].cpu().numpy())
        elif last:
            chunks.append(I.crossfade(prev.cpu().numpy(), w[0].cpu().numpy(), ov_w))
            fm.tqdm = orig_tqdm
            break
        else:
            chunks.append(I.crossfade(prev.cpu().numpy(), w[0, :-ov_w].cpu().numpy(), ov_w))
        prev = w[0, -ov_w:]
        done += vt.size(2) - ov_f
    fm.tqdm = orig_tqdm
    return np.concatenate(chunks).astype("float32"), sr


def main():
    import librosa
    import soundfile as sf
    import torch

    os.chdir(SEED_VC)  # код Seed-VC ищет веса и настройки относительно своей папки (./checkpoints)
    sys.path.insert(0, str(SEED_VC))
    import inference as I  # noqa: E402
    log("грузим Seed-VC")
    models = I.load_models(argparse.Namespace(f0_condition=True, checkpoint=None, config=None, fp16=False))
    models[3].to("cpu")

    def vc(job, out):
        od = Path(job["out_dir"])
        od.mkdir(parents=True, exist_ok=True)
        n = int(job.get("takes", 1))
        sr = models[6]["sampling_rate"]
        clean = bool(job.get("clean", True))
        src = librosa.load(job["source"], sr=sr)[0]
        ref = librosa.load(job["ref"], sr=sr)[0]
        if clean:
            src = polish.prepare(src, sr)
        for k in range(1, n + 1):
            seed = int(job.get("seed", 0)) + k
            last = [-1.0]

            def prog(p, _k=k):
                p = ((_k - 1) + p) / n
                if p - last[0] >= 0.01:
                    last[0] = p
                    out(event="progress", pct=round(p, 3))

            with torch.no_grad():
                y, sr = convert(I, models, src, ref, int(job.get("steps", 50)), float(job.get("cfg", CFG)),
                                bool(job.get("auto_f0", True)), float(job.get("shift", 0)), seed, prog)
            if clean:
                y = polish.finish(y, ref, sr)
            p = od / f"{job.get('name', 'vc')}_{k}.wav"
            sf.write(p, y, sr)
            out(event="take", k=k, path=str(p), sr=sr, sec=round(len(y) / sr, 2), seed=seed, engine="seedvc")
            out(event="progress", pct=round(k / n, 3))

    def emph(job, out):
        """выделить слова интонацией: участок чуть длиннее, выше и громче; голос персонажа собирается заново"""
        sr = models[6]["sampling_rate"]
        src = librosa.load(job["source"], sr=sr)[0]
        ref = librosa.load(job["ref"], sr=sr)[0]
        spans = sorted((float(a), float(b)) for a, b in job["spans"] if float(b) > float(a))
        src, spans = polish.stretch_spans(src, sr, spans, float(job.get("stretch", EMPH_STRETCH)))
        st = float(job.get("semitones", EMPH_SEMITONES))
        seed = int(job.get("seed", 0)) + 1
        last = [-1.0]

        def prog(p):
            if p - last[0] >= 0.01:
                last[0] = p
                out(event="progress", pct=round(p, 3))

        with torch.no_grad():
            y, sr = convert(I, models, src, ref, int(job.get("steps", 50)), float(job.get("cfg", CFG)), True, 0.0, seed,
                            prog, lambda f0, fps: polish.raise_spans(f0, fps, spans, st))
        y = polish.gain_spans(y, sr, spans, float(job.get("db", EMPH_DB)))
        y = polish.finish(y, ref, sr)
        od = Path(job["out_dir"])
        od.mkdir(parents=True, exist_ok=True)
        p = od / f"{job.get('name', 'emph')}_1.wav"
        sf.write(p, y, sr)
        out(event="progress", pct=1.0)
        out(event="take", k=1, path=str(p), sr=sr, sec=round(len(y) / sr, 2), seed=seed, engine=job.get("engine", "seedvc"))

    serve({"vc": vc, "emph": emph}, engine="seedvc")


if __name__ == "__main__":
    main()
