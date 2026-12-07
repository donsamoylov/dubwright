"""Чистка записи до переноса голоса и доводка после.

Запись может быть корявой (тихо, шум, глухой микрофон), а персонаж должен звучать чисто:
- до переноса: срез гула ниже 70 Гц, обрезка тишины по краям, окраска как у чистой речи
  (глухой микрофон «открывается»), ровная громкость. Шумодав до переноса не ставим: по замерам 07.12
  он снижает сходство с персонажем;
- высота: рисунок интонации из записи (где вверх, где вниз, ударные места), а средняя высота
  и размах — как у персонажа;
- после переноса: окраска по образцу (убирает металл 2–4 кГц и шип), ровная громкость, мягкие края.
Только numpy, scipy, librosa: новых моделей нет.

speech_ltas.npy — средний спектр чистой речи (дБ, 1025 полос при 44,1 кГц и n_fft 2048), усреднен
по образцам игры Hale, Reyes, Ward, Kade, Clara (мужские и женские голоса), см. make_speech_curve().
"""
from pathlib import Path

import numpy as np

N_FFT, HOP = 2048, 512
SPEECH = Path(__file__).with_name("speech_ltas.npy")


def _stft(y):
    import librosa
    return librosa.stft(y, n_fft=N_FFT, hop_length=HOP)


def _istft(S, n):
    import librosa
    return librosa.istft(S, hop_length=HOP, length=n)


def highpass(y, sr, hz=70):
    from scipy.signal import butter, sosfiltfilt
    return sosfiltfilt(butter(4, hz, "hp", fs=sr, output="sos"), y).astype(np.float32)


def denoise(y, strength=1.0, floor_db=-20):
    """Спектральный вентиль: профиль шума по самым тихим кадрам, мягкая маска по Винеру."""
    from scipy.ndimage import uniform_filter
    S = _stft(y)
    mag = np.abs(S)
    e = mag.mean(0)
    quiet = e <= np.quantile(e, 0.15)
    if quiet.sum() < 3:
        return y
    noise = mag[:, quiet].mean(1, keepdims=True)
    snr = mag ** 2 / (noise ** 2 * (1 + strength) + 1e-12)
    gain = np.clip(1 - 1 / np.maximum(snr, 1e-6), 0, 1)
    gain = uniform_filter(gain, size=(3, 5))
    gain = np.maximum(gain, 10 ** (floor_db / 20))
    return _istft(S * gain, len(y)).astype(np.float32)


def trim(y, sr, top_db=40, pad=0.15):
    import librosa
    _, (a, b) = librosa.effects.trim(y, top_db=top_db, frame_length=2048, hop_length=512)
    p = int(pad * sr)
    return y[max(0, a - p):min(len(y), b + p)]


def active_db(y):
    """Громкость речи: среднее по самым громким 30 % кадров, дБ."""
    import librosa
    r = librosa.feature.rms(y=y, frame_length=2048, hop_length=512)[0]
    top = np.sort(r)[int(len(r) * 0.7):]
    return 20 * np.log10(np.sqrt(np.mean(top ** 2)) + 1e-9)


def level(y, target_db=-20.0, peak_db=-1.0):
    y = y * 10 ** ((target_db - active_db(y)) / 20)
    pk = np.max(np.abs(y)) + 1e-9
    lim = 10 ** (peak_db / 20)
    if pk > lim:  # мягкое ограничение пиков, а не общий спуск громкости
        y = np.tanh(y / lim) * lim
    return y.astype(np.float32)


def fades(y, sr, ms=12):
    n = min(len(y) // 4, int(sr * ms / 1000))
    if n > 1:
        y = y.copy()
        y[:n] *= np.linspace(0, 1, n)
        y[-n:] *= np.linspace(1, 0, n)
    return y


def prepare(y, sr):
    """Запись → вход для переноса: без гула ниже 70 Гц, без тишины по краям, ровная громкость.
    Верхи не поднимаем: подъем усиливал хрип и шип записи (замеры 7 дек 2026)."""
    return level(trim(highpass(y, sr), sr), -20.0)


# --- высота ---

def _medfilt_runs(lf, voiced, k=5):
    """Медиана по каждому участку с голосом: убирает дрожь и случайные скачки октавы."""
    from scipy.signal import medfilt
    out = lf.copy()
    i, n = 0, len(lf)
    while i < n:
        if not voiced[i]:
            i += 1
            continue
        j = i
        while j < n and voiced[j]:
            j += 1
        if j - i >= k:
            out[i:j] = medfilt(lf[i:j], k)
        i = j
    return out


def _robust(x):
    m = np.median(x)
    return m, 1.4826 * np.median(np.abs(x - m)) + 1e-6


def _frames16(y16, n):
    pad = np.pad(y16, (320, 320 + 640))
    return np.stack([pad[i * 160: i * 160 + 640] for i in range(n)])


def smooth_f0(f0, y16, gap_ms=150, win=5):
    """Высота без хрипа (шаг 10 мс, вход 16 кГц): медиана, починка октав, хриплые провалы внутри голоса
    заполняются по прямой (громко и спектр низкий — это голос, а не с/ш/ф), щелчки короче 40 мс убираются,
    дрожь сглаживается окном ~50 мс. Ударения и рисунок интонации остаются."""
    v = f0 > 1
    n = len(f0)
    if v.sum() < 5:
        return f0
    fr = _frames16(np.asarray(y16, dtype=np.float32), n)
    e = 10 * np.log10((fr ** 2).mean(1) + 1e-12)
    S = np.abs(np.fft.rfft(fr * np.hanning(640), axis=1))
    fq = np.fft.rfftfreq(640, 1 / 16000)
    cen = (S * fq).sum(1) / (S.sum(1) + 1e-12)
    lf = _medfilt_runs(np.log(np.where(v, f0, 1.0)), v, k=5)
    med = np.median(lf[v])
    lim = 0.7 * np.log(2)
    for i in np.where(v)[0]:
        while lf[i] < med - lim:
            lf[i] += np.log(2)
        while lf[i] > med + lim:
            lf[i] -= np.log(2)
    idx = np.where(v)[0]
    v2 = v.copy()
    for a, b in zip(idx[:-1], idx[1:]):
        if 1 < b - a <= gap_ms // 10 + 1:
            mid = np.arange(a + 1, b)
            if ((e[mid] > e.max() - 30) & (cen[mid] < 1800)).mean() > 0.6:
                lf[a + 1:b] = np.linspace(lf[a], lf[b], b - a + 1)[1:-1]
                v2[a + 1:b] = True
    out = lf.copy()
    w = np.hanning(win + 2)[1:-1]
    w /= w.sum()
    i = 0
    while i < n:
        if not v2[i]:
            i += 1
            continue
        j = i
        while j < n and v2[j]:
            j += 1
        if j - i < 4:
            v2[i:j] = False
        elif j - i >= win:
            seg = np.pad(lf[i:j], (win // 2, win // 2), mode="edge")
            out[i:j] = np.convolve(seg, w, mode="valid")
        i = j
    return np.where(v2, np.exp(out), 0.0)


def map_f0(f0_src, f0_ref, y16=None, range_min=0.8, range_max=1.5):
    """Рисунок интонации из записи, средняя высота и размах — персонажа. Вход и выход в Гц (numpy).
    С y16 (запись 16 кГц) высота сначала чистится от хрипа (smooth_f0), потом размах тянется не больше чем в 1,5 раза."""
    if (f0_src > 1).sum() < 3 or (f0_ref > 1).sum() < 3:
        return f0_src
    if y16 is not None:
        f0_src = smooth_f0(f0_src, y16)
    v = f0_src > 1
    out = np.zeros_like(f0_src)
    lf = np.log(f0_src[v]) if y16 is not None else _medfilt_runs(np.log(np.where(v, f0_src, 1.0)), v)[v]
    mu_a, sd_a = _robust(lf)
    mu_o, sd_o = _robust(np.log(f0_ref[f0_ref > 1]))
    k = float(np.clip(sd_o / sd_a, range_min, range_max))
    out[v] = np.exp((lf - mu_a) * k + mu_o)
    return out


# --- окраска ---

def ltas(y):
    """Средний спектр речи (самые громкие половина кадров)."""
    P = np.abs(_stft(y)) ** 2
    e = P.sum(0)
    return P[:, e >= np.quantile(e, 0.5)].mean(1) + 1e-12


def match_eq(y, ref, sr, lo=250, max_cut=12.0, max_boost=6.0, width_oct=1 / 3):
    """Окраска как у образца: разница средних спектров, сглаженная по третям октавы, ниже lo не трогаем."""
    return match_curve(y, 10 * np.log10(ltas(ref)), sr, lo, max_cut, max_boost, width_oct)


def match_curve(y, target_db, sr, lo=250, max_cut=12.0, max_boost=6.0, width_oct=1 / 3):
    """Окраска под заданный средний спектр (дБ по полосам STFT)."""
    import librosa
    f = librosa.fft_frequencies(sr=sr, n_fft=N_FFT)
    d = target_db - 10 * np.log10(ltas(y))
    band = (f >= 300) & (f < 1000)
    d -= d[band].mean()  # только форма спектра, громкость отдельно
    sm = d.copy()
    lf = np.log2(np.maximum(f, 1))
    for i in range(1, len(f)):
        w = np.abs(lf - lf[i]) <= width_oct / 2
        sm[i] = d[w].mean()
    sm = np.clip(sm, -max_cut, max_boost)
    ramp = np.clip((f - lo * 0.6) / (lo * 0.4), 0, 1)  # плавно включаем от 150 до 250 Гц
    g = 10 ** (sm * ramp / 20)
    S = _stft(y)
    return _istft(S * g[:, None], len(y)).astype(np.float32)


def finish(y, ref, sr):
    """Выход переноса → чистый голос персонажа."""
    y = highpass(y, sr, 60)
    y = match_eq(y, ref, sr, max_cut=9.0)
    y = level(y, -16.0)
    return fades(y, sr)


def make_speech_curve(wavs, sr=44100):
    """Собрать speech_ltas.npy: средний (в дБ) спектр нескольких чистых голосов, каждый к своей громкости."""
    import librosa
    curves = []
    for w in wavs:
        y = level(librosa.load(w, sr=sr)[0], -20.0)
        c = 10 * np.log10(ltas(y))
        f = librosa.fft_frequencies(sr=sr, n_fft=N_FFT)
        curves.append(c - c[(f >= 300) & (f < 1000)].mean())
    np.save(SPEECH, np.mean(curves, axis=0).astype(np.float32))


# --- выделение слов интонацией (реплики по тексту) ---

def _ramp(n, fade):
    """окно 0→1→0 с косинусными краями длиной fade отсчетов"""
    w = np.ones(n, dtype=np.float32)
    f = max(1, min(fade, n // 2))
    r = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, f, dtype=np.float32))
    w[:f] = r
    w[-f:] = r[::-1]
    return w


def stretch_spans(y, sr, spans, factor):
    """растянуть участки (сек) в factor раз; вернуть звук и новые границы участков"""
    import librosa
    if factor <= 1.0 or not spans:
        return y, spans
    out, new, pos, shift = [], [], 0, 0.0
    for a, b in spans:
        i, j = max(pos, int(a * sr)), min(len(y), int(b * sr))
        if j - i < int(0.05 * sr):
            new.append((a + shift, b + shift))
            continue
        out.append(y[pos:i])
        seg = librosa.effects.time_stretch(y[i:j], rate=1.0 / factor)
        out.append(seg.astype(np.float32))
        new.append((i / sr + shift, i / sr + shift + len(seg) / sr))
        shift += (len(seg) - (j - i)) / sr
        pos = j
    out.append(y[pos:])
    return np.concatenate(out).astype(np.float32), new


def raise_spans(f0, fps, spans, semitones):
    """поднять высоту на участках (мягко, края 60 мс); тишину (0) не трогать"""
    f0 = np.asarray(f0, dtype=np.float32).copy()
    k = np.ones_like(f0)
    for a, b in spans:
        i, j = max(0, int((a - 0.03) * fps)), min(len(f0), int((b + 0.03) * fps))
        if j > i:
            k[i:j] = np.maximum(k[i:j], 1 + (2 ** (semitones / 12) - 1) * _ramp(j - i, int(0.06 * fps)))
    voiced = f0 > 1
    f0[voiced] *= k[voiced]
    return f0


def gain_spans(y, sr, spans, db):
    """громче на участках (края 40 мс)"""
    g = np.ones(len(y), dtype=np.float32)
    for a, b in spans:
        i, j = max(0, int((a - 0.02) * sr)), min(len(y), int((b + 0.02) * sr))
        if j > i:
            g[i:j] = np.maximum(g[i:j], 1 + (10 ** (db / 20) - 1) * _ramp(j - i, int(0.04 * sr)))
    return (y * g).astype(np.float32)
