"""Движок Seed-VC: перенос голоса. Слова и паузы — из исходной записи, тембр — из образца.

  HF_HUB_OFFLINE=1 nice -n 10 ~/озвучка/models/env-vc/bin/python -I ~/озвучка/studio/engines/vc_worker.py
Код и веса Seed-VC: $DUBWRIGHT_SEED_VC или ~/озвучка/models/seed-vc (GPL-3.0, только чтение). Две модели, в памяти одна:
  "speech" — речевая, 22 кГц, идет вторым проходом поверх "pitch" (та ставит интонацию), лучший из CANDS дублей,
             остаток ухода высоты подтягивается (polish.pull_pitch): напрямую она улетала на верхах до +12 пт.
             Звучит живее и больше похожа на образец (замеры 21 дек 2026:
             чистых гармоник 2–3 кГц 37 % при 31–38 % у образца, сходство 0,83–0,85), но за интонацией записи
             следует свободнее (совпадение рисунка 0,86–0,90);
  "pitch"  — 44,1 кГц с высотой исходника (f0), сделана для пения: интонация записи точь-в-точь (0,99),
             но голос ровнее и «роботнее» (48 %, сходство 0,79).
На Mac: высота в float32 (MPS без float64), BigVGAN на процессоре (на MPS падает).

op "vc": {"source": wav, "ref": образец голоса, "model": "speech" | "pitch" (по умолчанию MODEL), "steps": 50 (pitch) / 30 (speech),
          "cfg": CFG, "auto_f0": true, "shift": 0 (полутоны), "clean": true, "takes": 1, "seed": int, "out_dir"}
  auto_f0 (только pitch): рисунок интонации из записи (где вверх, где вниз, ударные места), средняя высота и размах — персонажа.
  Раскат Р переносится из записи всегда (polish.keep_trill): сама модель делает Р гладкой, как английскую.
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
MODEL = "speech"
STEPS = {"speech": 30, "pitch": 50}  # у речевой 50 шагов не лучше 30 (замер)
PRE_STEPS = 25  # шагов прохода с высотой перед речевым: он задает только интонацию
PRE_W = 0.4     # его доля в полосе прогресса
PULL_ST = 3.0   # допуск высоты речевого прохода от цели, полутоны (polish.pull_pitch)
CANDS = 2       # дублей речевой модели на выбор (берется ближайший к целевой высоте)


def convert(I, models, s_np, r_np, steps, cfg, auto_f0, shift, seed, prog=None):
    """Тело inference.main() Seed-VC без записи файла; вход и выход — моно на частоте модели (numpy).
    У модели без высоты (f0_fn None) высота не подается: auto_f0 и shift не действуют."""
    import numpy as np
    import torch
    import torchaudio
    model, semantic_fn, f0_fn, vocoder_fn, campplus_model, mel_fn, mel_fn_args = models
    dev = I.device
    sr = mel_fn_args["sampling_rate"]
    hop = 512 if f0_fn is not None else 256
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
    fa = f0 = F0_ori = None
    if f0_fn is not None:
        fo = f0_fn(r16[0], thred=0.03)
        fa = f0_fn(s16[0], thred=0.03)
        F0_ori = torch.from_numpy(fo).float().to(dev)[None]
        # рисунок из записи (очищенный от хрипа), высота и размах персонажа
        f0n = polish.map_f0(fa, fo, s16[0].detach().cpu().numpy()) if auto_f0 else fa.copy()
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
    y = np.concatenate(chunks).astype("float32")
    # раскат Р: модель рисует Р гладкой (как английскую [ɹ]), удары языка переносим из записи
    return polish.keep_trill(y, s_np, sr, fa), sr


def off_target(f_out, f_tgt):
    """Доля звучащих кадров, где высота дубля ушла от целевой дальше 3 полутонов (кадры RMVPE, 10 мс)."""
    import numpy as np
    n = min(len(f_out), len(f_tgt))
    a, b = np.asarray(f_out[:n], dtype=np.float64), np.asarray(f_tgt[:n], dtype=np.float64)
    v = (a > 1) & (b > 1)
    if v.sum() < 10:
        return 1.0
    return float(np.mean(np.abs(12 * np.log2(a[v] / b[v])) > 3.0))


def main():
    import librosa
    import soundfile as sf
    import torch

    os.chdir(SEED_VC)  # код Seed-VC ищет веса и настройки относительно своей папки (./checkpoints)
    sys.path.insert(0, str(SEED_VC))
    import inference as I  # noqa: E402
    loaded = {}  # {"pitch" | "speech": models}; речевая грузится при первом дубле «speech» и остается

    def get(kind):
        if kind not in STEPS:
            raise ValueError(f"unknown model {kind!r}")
        if kind not in loaded:
            log("грузим Seed-VC:", kind)
            m = I.load_models(argparse.Namespace(f0_condition=kind == "pitch", checkpoint=None, config=None, fp16=False))
            m[3].to("cpu")
            loaded[kind] = m
        return loaded[kind]

    get("pitch")  # нужна обоим режимам

    def vc(job, out):
        od = Path(job["out_dir"])
        od.mkdir(parents=True, exist_ok=True)
        n = int(job.get("takes", 1))
        kind = job.get("model") or MODEL
        if kind not in loaded:
            out(event="progress", pct=0.0, note="loading model")
        speech = get(kind) if kind == "speech" else None
        pitch = get("pitch")
        sr = pitch[6]["sampling_rate"]
        clean = bool(job.get("clean", True))
        cfg, auto_f0, shift = float(job.get("cfg", CFG)), bool(job.get("auto_f0", True)), float(job.get("shift", 0))
        cands = max(1, int(job.get("cands", CANDS))) if speech else 0
        src = librosa.load(job["source"], sr=sr)[0]
        ref = librosa.load(job["ref"], sr=sr)[0]
        if clean:
            src = polish.prepare(src, sr)
        for k in range(1, n + 1):
            seed = int(job.get("seed", 0)) + k
            last = [-1.0]

            def prog(lo, hi, _k=k):
                def f(p):
                    p = ((_k - 1) + lo + (hi - lo) * p) / n
                    if p - last[0] >= 0.01:
                        last[0] = p
                        out(event="progress", pct=round(p, 3))
                return f

            score = None
            with torch.no_grad():
                # проход с высотой: интонация записи в высоте и размахе персонажа
                w = 1.0 if not speech else PRE_W
                y, _ = convert(I, pitch, src, ref, int(job.get("steps") or STEPS["pitch"]) if not speech else int(job.get("pre_steps", PRE_STEPS)),
                               cfg, auto_f0, shift, seed, prog(0.0, w))
                if speech:
                    # речевой проход поверх: живой тембр. Высоту он ведет сам и на прямой записи улетает на верхах
                    # (до +12 пт от цели, визг и дребезг); после прохода с высотой — до +6..8, и берем из cands
                    # дублей тот, что ближе к цели
                    sr2 = speech[6]["sampling_rate"]
                    y16 = librosa.resample(y, orig_sr=sr, target_sr=16000)
                    f_tgt = pitch[2](y16, thred=0.03)
                    s2 = librosa.resample(y, orig_sr=sr, target_sr=sr2)
                    r2 = librosa.resample(ref, orig_sr=sr, target_sr=sr2)
                    best = None
                    for c in range(cands):
                        lo = w + (1 - w) * c / cands
                        yc, _ = convert(I, speech, s2, r2, int(job.get("steps") or STEPS["speech"]), cfg, False, 0, seed + 1000 * c,
                                        prog(lo, lo + (1 - w) / cands))
                        fc = pitch[2](librosa.resample(yc, orig_sr=sr2, target_sr=16000), thred=0.03)
                        sc = off_target(fc, f_tgt)
                        log(f"кандидат {c + 1}: мимо цели {sc:.3f}")
                        if best is None or sc < best[0]:
                            best = (sc, yc, fc)
                    score, y, fc = best
                    if job.get("pull", True):  # что осталось дальше 3 пт от цели — подтянуть (только эти куски)
                        y, fixed = polish.pull_pitch(y, sr2, fc, f_tgt, PULL_ST)
                        log(f"подтянуто кадров {fixed:.3f}")
                    ref_out, sr_out = r2, sr2
                else:
                    ref_out, sr_out = ref, sr
            if clean:
                # размытие гребенки гармоник нужно только модели с высотой: у речевой верх и так как у живого голоса
                y = polish.finish(y, ref_out, sr_out, soften=0.0 if speech else 1.0)
            p = od / f"{job.get('name', 'vc')}_{k}.wav"
            sf.write(p, y, sr_out)
            extra = {} if score is None else {"off_target": round(score, 3)}
            out(event="take", k=k, path=str(p), sr=sr_out, sec=round(len(y) / sr_out, 2), seed=seed, engine="seedvc", model=kind, **extra)
            out(event="progress", pct=round(k / n, 3))

    serve({"vc": vc}, engine="seedvc")


if __name__ == "__main__":
    main()
