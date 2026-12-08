"""Лендинг Dubwright для GitHub Pages: docs/index.html (английский) и docs/ru/index.html (русский).

  python3 tools/build_site.py

Один шаблон, тексты по языкам. Для поисковиков: title / description, canonical, hreflang (en, ru, x-default),
Open Graph и Twitter, JSON-LD (SoftwareApplication, FAQPage), sitemap.xml, robots.txt.
Стили и демо: docs/assets/site.css, docs/assets/demo.js. Картинка для соцсетей: docs/assets/og-*.png.
"""
import html
import json
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
BASE = "https://donsamoylov.github.io/dubwright/"
REPO = "https://github.com/donsamoylov/dubwright"
VERSION = "0.2.1"
DOWNLOAD = REPO + "/releases/latest/download/Dubwright.zip"
FONTS = "https://fonts.googleapis.com/css2?family=Golos+Text:wght@400;500;600&family=Unbounded:wght@500;600&display=swap"

CHECK = '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8.5l3 3 7-7" fill="none" stroke="#3cc8f5" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>'
ARROW = '<svg width="28" height="16" viewBox="0 0 28 16" aria-hidden="true"><path d="M1 8h24M19 2l6 6-6 6" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"/></svg>'


def bars(heights):
    return "".join(f'<i style="height:{h}px"></i>' for h in heights)


YOU = bars([10, 22, 14, 30, 18, 26, 12, 20, 9])
CHAR = bars([12, 26, 18, 36, 22, 32, 14, 24, 10])


def sv(word):
    """«+» перед гласной → ударная гласная цветом (для образцов в тексте страницы)"""
    out, mark = "", False
    for c in word:
        if c == "+":
            mark = True
            continue
        out += f'<span class="sv">{c}́</span>' if mark else html.escape(c)
        mark = False
    return out


L = {
    "en": dict(
        path="", other="ru/", other_name="Русский", other_label="Русская версия",
        title="Dubwright: give your characters a voice on your Mac",
        desc="Free Mac app for voicing game and animation characters: record or type a line and hear it in the character’s voice. Russian stress control, runs locally.",
        keywords="character voice, voice cloning, voice conversion, text to speech, Russian stress, dubbing, game voice acting, Mac, Apple Silicon, Seed-VC",
        og_alt="Dubwright: your line in the character's voice",
        skip="Skip to content",
        nav=[("#ways", "How it works"), ("#stress", "Stress"), ("#install", "Install"), ("#faq", "Questions")],
        h1="Your line, in the character’s voice",
        lede="Dubwright is a Mac app for voicing game and animation characters. Say the line the way it should sound, or type it. The app speaks it in the character’s voice, right on your Mac.",
        cta="Get Dubwright", src="Source on GitHub",
        facts=["Free and open source (MIT)", "Apple Silicon, macOS 14 or later", "Nothing leaves your Mac"],
        win="Dubwright", your_line="Your line", tab_ru="Russian", tab_en="English",
        legend="White words are said with emphasis. Click a word to change it.",
        gen="Generate Take",
        ways_h="Two ways to give a line",
        ways_p="Pick a character, then say the line or type it. Each click makes one take, with a percentage while it works.",
        say_h="Say it yourself",
        say_p="Record the line with your own voice, or drop in a file. Your timing, stress, pauses and emotion stay; the voice becomes the character’s.",
        say_li=["Seed-VC voice conversion at 44 kHz", "Pitch is cleaned first, so a husky voice does not turn into rasp", "Average pitch and range follow the character"],
        type_h="Type it",
        type_p="Type the line and pick the language. The character’s own sample is cloned: ESpeech speaks Russian, VoxCPM2 speaks English.",
        type_li=["Stress is placed in every Russian word", "Words you mark are emphasized by the model itself", "Nothing is reprocessed after the model, so the voice stays steady"],
        type_demo="Зам+ок на двер+и…",
        stress_h="Russian stress, word by word",
        spec=[("з+амок", "castle"), ("зам+ок", "lock")],
        chip=("сл+оман", "emphasized"),
        points=[
            ("Placed automatically.", "RUAccent sets stress in every word, including «ё» and words whose stress depends on meaning."),
            ("One click to fix.", "Click a word and pick another vowel. The fix goes into a shared dictionary and applies to every later line."),
            ("Emphasis in the prompt.", "White words get logical emphasis. The model is asked to stress them, so nothing is bent afterwards."),
            ("Sample words read for you.", "The model needs the words of the voice sample. Leave them empty and Dubwright reads them with on-device recognition."),
        ],
        cast_h="Characters and takes",
        cast=[
            ("From a sample or a description", "Give 5–15 seconds of one voice, a text description, or both. With a description you get three variants to choose from."),
            ("Grouped by project", "Projects and groups in the sidebar; drag characters between groups. Change a character’s sample or name and its ID and takes stay."),
            ("Takes you keep", "Redo any take as a new variant, trash the ones you don’t need, and export the checked takes to Downloads as Character ID.wav."),
        ],
        priv_h="Stays on your Mac",
        priv_p=[
            "Every model runs locally on Apple Silicon. Recordings, samples and takes are never uploaded, and speech recognition runs on-device.",
            "On first launch Dubwright downloads the models, about 15 GB from GitHub and Hugging Face, into <code>~/озвучка/models</code>. Delete the app and that folder goes to the Trash; your characters and takes stay.",
        ],
        th=("Model", "What it does", "License"),
        models=[
            ("Seed-VC", "https://github.com/Plachtaa/seed-vc", "turns your recording into the character’s voice", "GPL-3.0"),
            ("ESpeech-TTS-1", "https://huggingface.co/ESpeech/ESpeech-TTS-1_SFT-256K", "Russian speech from text, with stress", "Apache-2.0"),
            ("RUAccent", "https://huggingface.co/ruaccent/accentuator", "Russian stress marks", "Apache-2.0"),
            ("VoxCPM2", "https://huggingface.co/mlx-community/VoxCPM2-8bit", "English speech from text", "Apache-2.0"),
            ("Qwen3-TTS VoiceDesign", "https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16", "a voice from a text description", "see model page"),
            ("Vocos", "https://huggingface.co/charactr/vocos-mel-24khz", "vocoder for ESpeech", "MIT"),
        ],
        inst_h="Install",
        req="macOS 14 or later, Apple Silicon (M1 or newer), Xcode Command Line Tools, about 18 GB of free space.",
        dl="Download Dubwright",
        steps=[
            ("Download Dubwright.zip, open it and drag Dubwright to Applications.", None),
            ("Open it. If macOS says it can’t verify the developer, click Done, then System Settings ▸ Privacy & Security ▸ Open Anyway. Or run once:", "xattr -dr com.apple.quarantine /Applications/Dubwright.app"),
            ("The first launch shows only the download screen until all models are in place; an interrupted download continues next time.", None),
        ],
        src_h="Or build it yourself",
        src_steps=[
            ("Get the code.", "git clone https://github.com/donsamoylov/dubwright.git ~/озвучка/studio"),
            ("Build and open the app.", "~/озвучка/studio/make_app.sh && open ~/озвучка/studio/Dubwright.app"),
        ],
        copy="Copy",
        faq_h="Questions",
        faq=[
            ("Is Dubwright free?", "Yes. Dubwright is free and open source under the MIT license. The models it downloads keep their own licenses, listed above."),
            ("Does Dubwright need the internet?", "Only to download the models on first launch. After that it works offline."),
            ("Which Macs does it run on?", "Macs with Apple Silicon (M1 or newer) on macOS 14 or later. Intel Macs are not supported."),
            ("Which languages does it speak?", "From text: Russian and English. From your recording: any language, because Dubwright converts the voice, not the words."),
            ("How long does one take take?", "A short line takes from a few seconds to about half a minute, depending on the Mac and the length. The first take after launch also loads the model."),
            ("Are my recordings sent anywhere?", "No. Everything, including speech recognition, runs on your Mac."),
            ("How do I remove it?", "Move Dubwright.app to the Trash. Two minutes later the models folder follows. Your characters, recordings and takes in ~/озвучка/studio are left alone."),
        ],
        foot="A Mac app for voicing characters.",
    ),
    "ru": dict(
        path="ru/", other="", other_name="English", other_label="English version",
        title="Dubwright: озвучка персонажей на Mac голосом героя",
        desc="Бесплатное приложение для Mac: озвучка персонажей игр и мультфильмов. Запишите или напечатайте реплику и получите ее голосом персонажа. Ударения под контролем.",
        keywords="озвучка персонажей, озвучка игр, клонирование голоса, синтез речи, изменение голоса, ударения, нейросеть для озвучки, Mac, Apple Silicon",
        og_alt="Dubwright: ваша реплика голосом персонажа",
        skip="К содержанию",
        nav=[("#ways", "Как это работает"), ("#stress", "Ударения"), ("#install", "Установка"), ("#faq", "Вопросы")],
        h1="Ваша реплика голосом персонажа",
        lede="Dubwright — приложение для Mac, которое озвучивает персонажей игр и мультфильмов. Скажите реплику так, как она должна звучать, или напечатайте ее. Приложение произнесет ее голосом персонажа прямо на вашем Mac.",
        cta="Установить Dubwright", src="Исходники на GitHub",
        facts=["Бесплатно, открытый код (MIT)", "Apple Silicon, macOS 14 и новее", "Ничего не уходит с вашего Mac"],
        win="Dubwright", your_line="Ваша реплика", tab_ru="Русский", tab_en="Английский",
        legend="Белые слова произносятся с выделением. Щелкните по слову, чтобы изменить.",
        gen="Сделать дубль",
        ways_h="Два способа задать реплику",
        ways_p="Выберите персонажа, затем скажите реплику или напечатайте ее. Один щелчок — один дубль, с процентом готовности.",
        say_h="Скажите сами",
        say_p="Запишите реплику своим голосом или перетащите файл. Ваш темп, ударения, паузы и эмоция остаются, а голос становится голосом персонажа.",
        say_li=["Перенос голоса Seed-VC, 44 кГц", "Высота голоса сначала очищается, поэтому сиплый голос не превращается в хрип", "Средняя высота и размах — как у персонажа"],
        type_h="Напечатайте",
        type_p="Введите реплику и выберите язык. Клонируется образец голоса самого персонажа: по-русски говорит ESpeech, по-английски VoxCPM2.",
        type_li=["Ударение стоит в каждом русском слове", "Отмеченные слова выделяет сама модель", "После модели звук не переделывается, голос не дрожит"],
        type_demo="Зам+ок на двер+и…",
        stress_h="Ударения в каждом слове",
        spec=[("з+амок", "крепость"), ("зам+ок", "на двери")],
        chip=("сл+оман", "с выделением"),
        points=[
            ("Сами собой.", "RUAccent ставит ударение в каждом слове, включая «ё» и слова, где ударение зависит от смысла."),
            ("Правка в один щелчок.", "Щелкните по слову и выберите другую гласную. Правка попадает в общий словарь и работает во всех следующих репликах."),
            ("Выделение — в запросе к модели.", "Белые слова получают логическое ударение. Модель сама произносит их с выделением, звук потом не гнется."),
            ("Слова образца — автоматически.", "Модели нужны слова из образца голоса. Если их не вписать, Dubwright распознает их прямо на Mac."),
        ],
        cast_h="Персонажи и дубли",
        cast=[
            ("По образцу или по описанию", "Дайте 5–15 секунд одного голоса, текстовое описание или и то и другое. По описанию вы получите три варианта на выбор."),
            ("По проектам", "Проекты и группы в боковой панели, персонажей можно перетаскивать между группами. При смене образца или имени номер персонажа и его дубли остаются."),
            ("Дубли под рукой", "Переделайте любой дубль в новый вариант, уберите лишние в корзину и выгрузите отмеченные в «Загрузки» как «Персонаж ID.wav»."),
        ],
        priv_h="Все остается на вашем Mac",
        priv_p=[
            "Все модели работают локально на Apple Silicon. Записи, образцы и дубли никуда не отправляются, распознавание речи тоже идет на самом Mac.",
            "При первом запуске Dubwright скачивает модели, около 15 ГБ с GitHub и Hugging Face, в папку <code>~/озвучка/models</code>. Удалите приложение, и эта папка уйдет в корзину; персонажи и дубли останутся.",
        ],
        th=("Модель", "Что делает", "Лицензия"),
        models=[
            ("Seed-VC", "https://github.com/Plachtaa/seed-vc", "переносит голос с вашей записи на голос персонажа", "GPL-3.0"),
            ("ESpeech-TTS-1", "https://huggingface.co/ESpeech/ESpeech-TTS-1_SFT-256K", "русская речь по тексту с ударениями", "Apache-2.0"),
            ("RUAccent", "https://huggingface.co/ruaccent/accentuator", "расстановка ударений", "Apache-2.0"),
            ("VoxCPM2", "https://huggingface.co/mlx-community/VoxCPM2-8bit", "английская речь по тексту", "Apache-2.0"),
            ("Qwen3-TTS VoiceDesign", "https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-VoiceDesign-bf16", "голос по текстовому описанию", "см. страницу модели"),
            ("Vocos", "https://huggingface.co/charactr/vocos-mel-24khz", "вокодер для ESpeech", "MIT"),
        ],
        inst_h="Установка",
        req="macOS 14 и новее, Apple Silicon (M1 и новее), Xcode Command Line Tools, около 18 ГБ свободного места.",
        dl="Скачать Dubwright",
        steps=[
            ("Скачайте Dubwright.zip, откройте его и перетащите Dubwright в «Программы».", None),
            ("Откройте приложение. Если macOS пишет, что не может проверить разработчика, нажмите «Готово», затем «Системные настройки» ▸ «Конфиденциальность и безопасность» ▸ «Все равно открыть». Или один раз выполните:", "xattr -dr com.apple.quarantine /Applications/Dubwright.app"),
            ("При первом запуске виден только экран загрузки, пока не скачаются все модели; прерванная загрузка продолжится в следующий раз.", None),
        ],
        src_h="Или соберите сами",
        src_steps=[
            ("Скачайте код.", "git clone https://github.com/donsamoylov/dubwright.git ~/озвучка/studio"),
            ("Соберите и откройте приложение.", "~/озвучка/studio/make_app.sh && open ~/озвучка/studio/Dubwright.app"),
        ],
        copy="Копировать",
        faq_h="Вопросы",
        faq=[
            ("Dubwright бесплатный?", "Да. Dubwright бесплатный, код открыт под лицензией MIT. У скачиваемых моделей свои лицензии, они перечислены выше."),
            ("Нужен ли Dubwright интернет?", "Только чтобы скачать модели при первом запуске. Потом приложение работает без сети."),
            ("На каких Mac работает?", "На Mac с Apple Silicon (M1 и новее) с macOS 14 и новее. Mac на Intel не поддерживаются."),
            ("На каких языках говорит?", "По тексту — на русском и английском. По вашей записи — на любом языке: Dubwright меняет голос, а не слова."),
            ("Сколько делается один дубль?", "Короткая реплика — от нескольких секунд до полуминуты, в зависимости от Mac и длины. Первый дубль после запуска еще и загружает модель."),
            ("Мои записи куда-то отправляются?", "Нет. Все, включая распознавание речи, работает на вашем Mac."),
            ("Как удалить?", "Перенесите Dubwright.app в корзину. Через две минуты за ним уйдет папка с моделями. Персонажи, записи и дубли в ~/озвучка/studio не трогаются."),
        ],
        foot="Приложение для Mac для озвучки персонажей.",
    ),
}


def page(lang):
    t = L[lang]
    pre = "../" if t["path"] else ""
    url = BASE + t["path"]
    e = html.escape
    jsonld = [
        {
            "@context": "https://schema.org", "@type": "SoftwareApplication", "name": "Dubwright",
            "description": t["desc"], "url": url, "image": BASE + f"assets/og-{lang}.png",
            "applicationCategory": "MultimediaApplication", "operatingSystem": "macOS 14 or later, Apple Silicon",
            "softwareVersion": VERSION, "downloadUrl": DOWNLOAD, "inLanguage": lang,
            "license": "https://opensource.org/licenses/MIT", "isAccessibleForFree": True,
            "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "author": {"@type": "Person", "name": "donsamoylov", "url": "https://github.com/donsamoylov"},
            "featureList": t["type_li"] + t["say_li"],
        },
        {
            "@context": "https://schema.org", "@type": "FAQPage",
            "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in t["faq"]],
        },
    ]
    nav = "".join(f'<a href="{h}">{e(n)}</a>' for h, n in t["nav"])
    facts = "".join(f"<li>{CHECK}{e(f)}</li>" for f in t["facts"])
    say_li = "".join(f"<li>{e(x)}</li>" for x in t["say_li"])
    type_li = "".join(f"<li>{e(x)}</li>" for x in t["type_li"])
    spec = "".join(f'<div class="row"><span>{sv(w)}</span><small>{e(s)}</small></div>' for w, s in t["spec"])
    chip = f'<div class="row"><span class="chip">{sv(t["chip"][0])}</span><small>{e(t["chip"][1])}</small></div>'
    points = "".join(f"<li><strong>{e(a)}</strong> {e(b)}</li>" for a, b in t["points"])
    cast = "".join(f"<div><h3>{e(a)}</h3><p>{e(b)}</p></div>" for a, b in t["cast"])
    priv = "".join(f"<p>{p}</p>" for p in t["priv_p"])
    rows = "".join(f'<tr><td><a href="{u}">{e(n)}</a></td><td>{e(d)}</td><td>{e(l)}</td></tr>' for n, u, d, l in t["models"])
    def step_list(items):
        return "".join(
            f'<li><p>{e(a)}</p>' + (f'<div class="code"><code>{e(c)}</code><button class="copy" type="button">{e(t["copy"])}</button></div>' if c else "") + "</li>"
            for a, c in items)
    steps = step_list(t["steps"])
    src_steps = step_list(t["src_steps"])
    faq = "".join(f"<details><summary>{e(q)}</summary><p>{e(a)}</p></details>" for q, a in t["faq"])
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{e(t["title"])}</title>
<meta name="description" content="{e(t["desc"])}">
<meta name="keywords" content="{e(t["keywords"])}">
<meta name="robots" content="index, follow, max-image-preview:large">
<link rel="canonical" href="{url}">
<link rel="alternate" hreflang="en" href="{BASE}">
<link rel="alternate" hreflang="ru" href="{BASE}ru/">
<link rel="alternate" hreflang="x-default" href="{BASE}">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Dubwright">
<meta property="og:title" content="{e(t["title"])}">
<meta property="og:description" content="{e(t["desc"])}">
<meta property="og:url" content="{url}">
<meta property="og:image" content="{BASE}assets/og-{lang}.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="{e(t["og_alt"])}">
<meta property="og:locale" content="{"ru_RU" if lang == "ru" else "en_US"}">
<meta property="og:locale:alternate" content="{"en_US" if lang == "ru" else "ru_RU"}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="{e(t["title"])}">
<meta name="twitter:description" content="{e(t["desc"])}">
<meta name="twitter:image" content="{BASE}assets/og-{lang}.png">
<meta name="theme-color" content="#141c26">
<link rel="icon" type="image/png" href="{pre}favicon.png">
<link rel="apple-touch-icon" href="{pre}apple-touch-icon.png">
<link rel="preconnect" href="https://fonts.googleapis.com">
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link rel="stylesheet" href="{FONTS}">
<link rel="stylesheet" href="{pre}assets/site.css">
<script type="application/ld+json">{json.dumps(jsonld, ensure_ascii=False)}</script>
</head>
<body>
<a class="skip" href="#main">{e(t["skip"])}</a>
<div class="wrap">
<header class="top">
  <a class="brand" href="{pre or "./"}"><img src="{pre}assets/icon-512.png" alt="" width="34" height="34">Dubwright</a>
  <nav aria-label="Main">{nav}</nav>
  <a class="lang" href="{pre}{t["other"]}" hreflang="{"en" if lang == "ru" else "ru"}" lang="{"en" if lang == "ru" else "ru"}">{e(t["other_name"])}</a>
</header>
<main id="main">
<div class="hero">
  <div>
    <h1>{e(t["h1"])}</h1>
    <p class="lede">{e(t["lede"])}</p>
    <div class="actions"><a class="btn" href="#install">{e(t["cta"])}</a><a href="{REPO}">{e(t["src"])}</a></div>
    <ul class="facts">{facts}</ul>
  </div>
  <div class="window" data-demo>
    <div class="bar"><i></i><i></i><i></i><span>{e(t["win"])}</span></div>
    <div class="body">
      <p class="label">{e(t["your_line"])}</p>
      <div class="seg" role="group"><button type="button" data-lang="ru" aria-pressed="true">{e(t["tab_ru"])}</button><button type="button" data-lang="en" aria-pressed="false">{e(t["tab_en"])}</button></div>
      <div class="line" aria-live="polite"></div>
      <p class="legend" hidden><b></b>{e(t["legend"])}</p>
      <div class="take"><button class="gen" type="button">{e(t["gen"])}</button><div class="wave" aria-hidden="true"></div><span class="pct"></span></div>
    </div>
  </div>
</div>

<section id="ways" aria-labelledby="ways-h">
  <h2 id="ways-h">{e(t["ways_h"])}</h2>
  <p class="intro">{e(t["ways_p"])}</p>
  <div class="ways">
    <div class="way">
      <div class="flow" aria-hidden="true"><div class="bubble you">{YOU}</div>{ARROW}<div class="bubble char">{CHAR}</div></div>
      <h3>{e(t["say_h"])}</h3><p>{e(t["say_p"])}</p><ul>{say_li}</ul>
    </div>
    <div class="way">
      <div class="flow" aria-hidden="true"><div class="bubble you text"><span>{sv(t["type_demo"])}</span></div>{ARROW}<div class="bubble char">{CHAR}</div></div>
      <h3>{e(t["type_h"])}</h3><p>{e(t["type_p"])}</p><ul>{type_li}</ul>
    </div>
  </div>
</section>

<section id="stress" aria-labelledby="stress-h">
  <h2 id="stress-h">{e(t["stress_h"])}</h2>
  <div class="stress">
    <div class="specimen" lang="ru">{spec}{chip}</div>
    <ul class="points">{points}</ul>
  </div>
</section>

<section aria-labelledby="cast-h">
  <h2 id="cast-h">{e(t["cast_h"])}</h2>
  <div class="cast">{cast}</div>
</section>

<section aria-labelledby="priv-h">
  <div class="private">
    <div><h2 id="priv-h">{e(t["priv_h"])}</h2>{priv}</div>
    <table><thead><tr><th>{e(t["th"][0])}</th><th>{e(t["th"][1])}</th><th>{e(t["th"][2])}</th></tr></thead><tbody>{rows}</tbody></table>
  </div>
</section>

<section id="install" aria-labelledby="install-h">
  <h2 id="install-h">{e(t["inst_h"])}</h2>
  <p class="req">{e(t["req"])}</p>
  <p><a class="btn" href="{DOWNLOAD}">{e(t["dl"])}</a></p>
  <ol class="steps">{steps}</ol>
  <h3>{e(t["src_h"])}</h3>
  <ol class="steps">{src_steps}</ol>
</section>

<section id="faq" aria-labelledby="faq-h">
  <h2 id="faq-h">{e(t["faq_h"])}</h2>
  <div class="faq">{faq}</div>
</section>
</main>
</div>
<footer><div class="wrap"><span>Dubwright {VERSION}. {e(t["foot"])}</span><a href="{REPO}">GitHub</a><a href="{pre}{t["other"]}" hreflang="{"en" if lang == "ru" else "ru"}">{e(t["other_label"])}</a></div></footer>
<script src="{pre}assets/demo.js" defer></script>
</body>
</html>
"""


def main():
    for lang in L:
        out = DOCS / L[lang]["path"] / "index.html"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(page(lang), encoding="utf-8")
    today = date.today().isoformat()
    alt = f'<xhtml:link rel="alternate" hreflang="en" href="{BASE}"/><xhtml:link rel="alternate" hreflang="ru" href="{BASE}ru/"/>'
    (DOCS / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n'
        + "".join(f"  <url><loc>{BASE}{p}</loc><lastmod>{today}</lastmod>{alt}</url>\n" for p in ("", "ru/"))
        + "</urlset>\n", encoding="utf-8")
    (DOCS / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {BASE}sitemap.xml\n", encoding="utf-8")
    print("ok:", ", ".join(str((DOCS / L[x]["path"] / "index.html").relative_to(ROOT)) for x in L))


if __name__ == "__main__":
    main()
