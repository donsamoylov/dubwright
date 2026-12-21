"""Чистка записи до переноса голоса и доводка после.

Запись может быть корявой (тихо, шум, глухой микрофон), а персонаж должен звучать чисто:
- до переноса: срез гула ниже 70 Гц, обрезка тишины по краям, окраска как у чистой речи
  (глухой микрофон «открывается»), ровная громкость. Шумодав до переноса не ставим: по замерам 07.12
  он снижает сходство с персонажем;
- высота: рисунок интонации из записи (где вверх, где вниз, ударные места), а средняя высота
  и размах — как у персонажа;
- после переноса: окраска по образцу (убирает металл 2–4 кГц и шип), размытая гребенка гармоник выше 3 кГц
  (soften_hf), ровная громкость без искажений (limit), мягкие края.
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


def limit(y, sr, peak_db=-1.0, hold_ms=15.0):
    """Потолок пиков без искажений: усиление снижается плавно (за ~2·hold_ms) только вокруг пиков выше порога,
    остальной звук не меняется. Раньше стоял tanh по всему сигналу: при громкости -16 дБ пики речи (0,98)
    почти всегда выше -1 дБ, и tanh гнул каждую громкую гласную — искажения в 2–4 кГц всего на 14–17 дБ
    тише сигнала, «металл» местами (замеры 8 дек 2026). Только numpy и scipy."""
    from scipy.ndimage import minimum_filter1d, uniform_filter1d
    y = np.asarray(y, dtype=np.float32)
    lim = 10 ** (peak_db / 20)
    a = np.abs(y)
    if a.size == 0 or a.max() <= lim:
        return y
    need = np.minimum(1.0, lim / np.maximum(a, 1e-9))
    w = 2 * max(1, int(sr * hold_ms / 1000)) + 1
    # минимум по окну, затем среднее по окну той же ширины: усиление нигде не выше нужного и меняется плавно
    g = uniform_filter1d(minimum_filter1d(need, w, mode="nearest"), w, mode="nearest")
    return np.clip(y * g, -lim, lim).astype(np.float32)


def level(y, target_db=-20.0, peak_db=-1.0, sr=44100):
    y = y * 10 ** ((target_db - active_db(y)) / 20)
    return limit(y, sr, peak_db)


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
    return level(trim(highpass(y, sr), sr), -20.0, sr=sr)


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


def _fix_octaves(lf, v, jump=0.6, max_ms=150):
    """Починка октавных ошибок высоты: только короткие куски (до 150 мс), которые отделены от соседей скачком
    больше 0,6 октавы за один кадр (10 мс) — так голос не ходит, это сбой измерения. Кусок сдвигается на целые
    октавы к соседям. Плавные взлеты и падения любой глубины не трогаем: раньше все дальше 0,7 октавы от средней
    высоты сдвигалось на октаву, и у выразительной речи ударный взлет уходил вниз, а падение в конце фразы — вверх
    (10 % кадров, скачки внутри слога; замеры 21 дек 2026)."""
    o = np.log(2)
    lf = lf.copy()
    n = len(lf)
    i = 0
    while i < n:
        if not v[i]:
            i += 1
            continue
        j = i
        while j < n and v[j]:
            j += 1
        cuts = [i] + [k for k in range(i + 1, j) if abs(lf[k] - lf[k - 1]) > jump * o] + [j]
        for _ in range(3):  # после сдвига соседний скачок может исчезнуть
            changed = False
            for a, b in zip(cuts[:-1], cuts[1:]):
                if b - a > max_ms // 10:
                    continue
                left = lf[a - 1] if a > i else None
                right = lf[b] if b < j else None
                if left is not None and right is not None:
                    d1, d2 = left - lf[a], right - lf[b - 1]
                    if abs(d1) <= jump * o or abs(d2) <= jump * o or d1 * d2 < 0:
                        continue
                    shift = np.round((d1 + d2) / 2 / o) * o
                elif (left is not None or right is not None) and b - a <= 6 and j - i >= 3 * (b - a):
                    d = left - lf[a] if left is not None else right - lf[b - 1]
                    if abs(d) <= jump * o:
                        continue
                    shift = np.round(d / o) * o
                else:
                    continue
                if shift:
                    lf[a:b] += shift
                    changed = True
            if not changed:
                break
        i = j
    return lf


def _soft_range(x, lo, hi, knee):
    """Мягкие границы: ближе knee к границе ход сжимается, за границу значение не выходит."""
    x = np.where(x > hi - knee, hi - knee + knee * np.tanh((x - (hi - knee)) / knee), x)
    return np.where(x < lo + knee, lo + knee - knee * np.tanh(((lo + knee) - x) / knee), x)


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
    lf = _fix_octaves(lf, v)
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
    С y16 (запись 16 кГц) высота сначала чистится от хрипа (smooth_f0), потом размах тянется не больше чем в 1,5 раза
    и мягко удерживается в пределах высоты образца (от 2 до 98 % его кадров с запасом в полутон, но не уже ±7
    полутонов от средней): без границ пики выразительной записи улетали выше всего, что есть в образце (627 Гц при
    потолке образца 545), голос пищал и переставал быть похожим."""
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
    st = np.log(2) / 12
    lo, hi = np.percentile(np.log(f0_ref[f0_ref > 1]), [2, 98])
    lo, hi = min(lo - st, mu_o - 7 * st), max(hi + st, mu_o + 7 * st)
    out[v] = np.exp(_soft_range((lf - mu_a) * k + mu_o, lo, hi, 3 * st))
    return out


# --- раскат Р ---

def _env_db(y, sr):
    """Огибающая речи (150–6000 Гц), дБ, шаг 1 мс, окно 5 мс."""
    import librosa
    from scipy.signal import butter, sosfiltfilt
    y = sosfiltfilt(butter(4, [150, 6000], "bp", fs=sr, output="sos"), y)
    h = sr // 1000
    return 20 * np.log10(librosa.feature.rms(y=y, frame_length=5 * h, hop_length=h, center=True)[0] + 1e-6)


def _lp(x, hz):
    from scipy.signal import butter, sosfiltfilt
    return sosfiltfilt(butter(2, hz, "lp", fs=1000, output="sos"), x)


def _top(L):
    """Верхняя огибающая без смыканий: максимум по 45 мс, сглаженный до 8 Гц."""
    from scipy.ndimage import maximum_filter1d
    return _lp(maximum_filter1d(L, 45), 8)


def trills(src, sr, f0=None, prom=8.0):
    """Участки раската Р в записи: 2 и больше коротких провала огибающей подряд с шагом 24–55 мс (18–40 Гц).
    Хрип (пульсы чаще 40 Гц) по шагу не проходит; с f0 (RMVPE, 16 кГц, шаг 10 мс) отбрасываются еще места,
    где высота проваливается на октаву вниз (скрип связок, а не язык). Выход: [(начало, конец)] в мс."""
    from scipy.signal import find_peaks
    L = _lp(_env_db(src, sr), 45)
    T = _top(L)
    act = T > T.max() - 25
    pk, _ = find_peaks(-L, prominence=prom, width=(2, 30))
    pk = [p for p in pk if act[p] and T[p] - L[p] >= prom]
    groups, g = [], []
    for p in pk + [10 ** 9]:
        if g and 24 <= p - g[-1] <= 55:
            g.append(p)
            continue
        if len(g) >= 2:
            groups.append((g[0] - 25, g[-1] + 25))
        g = [p]
    if f0 is not None and (np.asarray(f0) > 1).sum() > 5:
        f0 = np.asarray(f0)
        med = np.median(f0[f0 > 1])
        keep = []
        for a, b in groups:
            seg = f0[max(0, a // 10):b // 10 + 1]
            vs = seg[seg > 1]
            near = f0[max(0, a // 10 - 3):b // 10 + 4]
            near = near[near > 1]
            if len(vs) >= 0.5 * len(seg) and (near < 0.7 * med).mean() <= 0.1:
                keep.append((a, b))
        groups = keep
    return groups


def keep_trill(y, src, sr, f0=None, max_cut=25.0, ramp_ms=10):
    """Раскат Р из записи в голос персонажа. Seed-VC слышит запись кадрами по 20 мс (whisper) и рисует Р
    гладкой, как английскую [ɹ]: удары языка (провалы ~25 Гц) пропадают. Здесь на найденных участках раската
    (trills) огибающая выхода получает те же провалы, что в записи; вне их звук не меняется.
    y и src — моно одной частоты и одной разметки по времени (выход convert и его вход)."""
    groups = trills(src, sr, f0)
    if not groups:
        return y
    n = min(len(y), len(src))
    Ls = _lp(_env_db(src[:n], sr), 45)
    Lo = _lp(_env_db(y[:n], sr), 45)
    m = min(len(Ls), len(Lo))
    Ls, Lo = Ls[:m], Lo[:m]
    want = Ls - _top(Ls)  # провалы записи, дБ (0 на открытой фазе)
    have = Lo - _top(Lo)
    w = np.zeros(m)
    for a, b in groups:
        a, b = max(0, a), min(m, b)
        if b - a < 2 * ramp_ms:
            continue
        r = np.ones(b - a)
        ramp = 0.5 - 0.5 * np.cos(np.linspace(0, np.pi, ramp_ms))
        r[:ramp_ms], r[-ramp_ms:] = ramp, ramp[::-1]
        w[a:b] = np.maximum(w[a:b], r)
    g = np.clip(want - have, -max_cut, 0) * w
    gain = 10 ** (np.interp(np.arange(len(y)) / sr * 1000, np.arange(m), g) / 20)
    return (y * gain).astype(np.float32)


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


def soften_hf(y, sr, amount=1.0, lo=3000.0, hi=5000.0, width_hz=450.0):
    """Верх без «робота»: вокодер (BigVGAN у Seed-VC, Vocos у ESpeech) рисует выше 3 кГц слишком чистую гребенку
    гармоник, у живого голоса там больше шума. Кадров с гармониками выше 3 кГц на 15 дБ над промежутками:
    Seed-VC 41 %, ESpeech 21 %, образец 14 % (замеры 8 дек 2026) — это и слышно как металл.
    Здесь выше 3 кГц (полностью с 5 кГц) гребенка размывается по частоте окном ~450 Гц, в логарифме, на долю
    amount; энергия в полосе сохраняется, фаза и все ниже 3 кГц не меняются (раскат Р и окраска на месте)."""
    from scipy.ndimage import uniform_filter1d
    if amount <= 0:
        return y
    S = _stft(y)
    M = np.abs(S) + 1e-9
    f = np.fft.rfftfreq(N_FFT, 1 / sr)
    w = max(3, int(round(width_hz / (sr / N_FFT))) | 1)
    E = uniform_filter1d(M ** 2, w, axis=0, mode="nearest")
    a = (amount * np.clip((f - lo) / (hi - lo), 0, 1))[:, None]
    M2 = np.exp((1 - a) * np.log(M) + a * 0.5 * np.log(E))
    M2 *= np.sqrt(E / (uniform_filter1d(M2 ** 2, w, axis=0, mode="nearest") + 1e-18))
    return _istft(S / M * M2, len(y)).astype(np.float32)


def finish(y, ref, sr, soften=1.0):
    """Выход переноса → чистый голос персонажа. soften — доля размытия гребенки гармоник выше 3 кГц (soften_hf)."""
    y = highpass(y, sr, 60)
    y = match_eq(y, ref, sr, max_cut=9.0)
    y = soften_hf(y, sr, soften)
    y = level(y, -16.0, sr=sr)
    return fades(y, sr)


def make_speech_curve(wavs, sr=44100):
    """Собрать speech_ltas.npy: средний (в дБ) спектр нескольких чистых голосов, каждый к своей громкости."""
    import librosa
    curves = []
    for w in wavs:
        y = level(librosa.load(w, sr=sr)[0], -20.0, sr=sr)
        c = 10 * np.log10(ltas(y))
        f = librosa.fft_frequencies(sr=sr, n_fft=N_FFT)
        curves.append(c - c[(f >= 300) & (f < 1000)].mean())
    np.save(SPEECH, np.mean(curves, axis=0).astype(np.float32))


def tidy(y, sr):
    """Речь по тексту: модель уже говорит голосом образца, окраску не трогаем (подгонка к шумному образцу
    давала жесткий призвук 2–4 кГц); только срез гула, ровная громкость (limit, без искажений), мягкие края.
    soften_hf здесь не нужен: у дублей ESpeech гребенка выше 3 кГц близка к образцу (10 % против 14 %)."""
    return fades(level(highpass(y, sr, 60), -16.0, sr=sr), sr)


def _psola(x, sr, f0, ratio, hop):
    """TD-PSOLA одного звучащего куска: высота × ratio (покадрово, шаг hop секунд), длительность и форманты прежние."""
    n = len(x)
    t_fr = (np.arange(len(f0)) + 0.5) * hop * sr
    per = lambda t: sr / max(float(np.interp(t, t_fr, f0)), 50.0)  # noqa: E731
    lp = np.convolve(x, np.hanning(int(sr / 800) | 1), "same")  # метки по сглаженной волне
    marks = [int(np.argmax(lp[: int(per(0)) + 1]))]
    while True:
        T = per(marks[-1])
        a, b = int(marks[-1] + 0.75 * T), int(marks[-1] + 1.25 * T) + 1
        if b >= n:
            break
        marks.append(a + int(np.argmax(lp[a:b])))
    marks = np.asarray(marks)
    if len(marks) < 4:
        return x
    y, wsum = np.zeros(n), np.zeros(n)
    t = float(marks[0])
    while t < marks[-1]:
        i = int(np.argmin(np.abs(marks - t)))
        T = int(per(marks[i]))
        a0, a1 = marks[i] - T, marks[i] + T
        s0 = int(round(t)) - T
        if a0 >= 0 and a1 <= n and s0 >= 0 and s0 + 2 * T <= n:
            w = np.hanning(2 * T)
            y[s0:s0 + 2 * T] += x[a0:a1] * w
            wsum[s0:s0 + 2 * T] += w
        T_loc = marks[min(i + 1, len(marks) - 1)] - marks[max(i, 0) if i + 1 < len(marks) else i - 1]  # шаг меток записи
        t += T_loc / max(float(np.interp(t, t_fr, ratio)), 0.25)
    ok = wsum > 0.3
    out = x.astype(np.float64).copy()
    out[ok] = y[ok] / wsum[ok]
    return out.astype(np.float32)


def pull_pitch(y, sr, f_out, f_tgt, tol=3.0, hop=0.01):
    """Где высота дубля (f_out) ушла от целевой (f_tgt) дальше tol полутонов, подтянуть ее к границе допуска.
    Речевая модель Seed-VC ведет высоту сама и на верхах улетает (визг, дребезг). Правятся только такие куски
    (TD-PSOLA, тембр и длительность прежние), остальной сигнал не трогается. Кадры f0 — по hop секунд.
    Возвращает (сигнал, доля исправленных звучащих кадров)."""
    n = min(len(f_out), len(f_tgt))
    fo, ft = np.asarray(f_out[:n], dtype=np.float64), np.asarray(f_tgt[:n], dtype=np.float64)
    v = (fo > 1) & (ft > 1)
    dev = np.zeros(n)
    dev[v] = 12 * np.log2(fo[v] / ft[v])
    shift = _soft_range(dev, -tol, tol, 1.0) - dev  # полутоны, 0 внутри допуска
    shift[np.abs(shift) < 0.15] = 0
    if not np.any(shift):
        return y, 0.0
    shift = np.convolve(shift, np.hanning(7) / np.hanning(7).sum(), "same")  # без рывков высоты
    ratio = 2 ** (shift / 12)
    voiced = fo > 1
    out = y.astype(np.float32).copy()
    edge = int(0.008 * sr)
    i = 0
    while i < n:
        if not voiced[i]:
            i += 1
            continue
        j = i
        while j < n and voiced[j]:
            j += 1
        if np.any(np.abs(shift[i:j]) > 0.05) and j - i >= 4:
            a, b = int(i * hop * sr), min(int(j * hop * sr), len(y))
            seg = _psola(y[a:b].astype(np.float64), sr, fo[i:j], ratio[i:j], hop)
            if len(seg) > 4 * edge:
                w = np.ones(len(seg))
                w[:edge], w[-edge:] = np.linspace(0, 1, edge), np.linspace(1, 0, edge)
                out[a:b] = (seg * w + y[a:b] * (1 - w)).astype(np.float32)
        i = j
    return out, float(np.mean(np.abs(shift[voiced]) > 0.15))
