"""Картинки для соцсетей (Open Graph, 1200×630): docs/assets/og-en.png и og-ru.png. Шрифт — системный SF Pro."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
W, H = 1200, 630
SF = "/System/Library/Fonts/SFNS.ttf"
TEXT = {
    "en": ("Your line, in the", "character’s voice", "A Mac app for voicing game and animation characters.", "Record or type a line. Runs locally on Apple Silicon."),
    "ru": ("Ваша реплика", "голосом персонажа", "Приложение для Mac: озвучка персонажей игр и мультфильмов.", "Запись или текст, ударения, все локально на Apple Silicon."),
}


def font(size, weight, width=100):
    f = ImageFont.truetype(SF, size)
    f.set_variation_by_axes([width, min(96, max(17, size)), 400, weight])  # ширина, оптический размер, GRAD, насыщенность
    return f


def make(lang):
    im = Image.new("RGB", (W, H), (20, 28, 38))
    glow = Image.new("RGB", (W, H), (20, 28, 38))
    d = ImageDraw.Draw(glow)
    d.ellipse((620, -260, 1420, 520), fill=(18, 92, 112))
    im = Image.blend(im, glow.filter(ImageFilter.GaussianBlur(160)), 0.85)
    icon = Image.open(ROOT / "app/Icon/C.png").convert("RGBA").resize((260, 260), Image.LANCZOS)
    im.paste(icon, (880, 72), icon)
    d = ImageDraw.Draw(im)
    l1, l2, s1, s2 = TEXT[lang]
    d.text((72, 84), "Dubwright", font=font(36, 700), fill=(147, 165, 183))
    big = font(76, 760, 104)
    d.text((70, 200), l1, font=big, fill=(231, 237, 242))
    d.text((70, 290), l2, font=big, fill=(231, 237, 242))
    small = font(29, 420)
    d.text((72, 446), s1, font=small, fill=(201, 213, 223))
    d.text((72, 488), s2, font=small, fill=(201, 213, 223))
    # полоса градиента иконки: голос персонажа
    for x in range(72, 72 + 220):
        t = (x - 72) / 219
        a, b = ((60, 200, 245), (139, 92, 246)) if t < 0.55 else ((139, 92, 246), (224, 75, 168))
        u = t / 0.55 if t < 0.55 else (t - 0.55) / 0.45
        d.line((x, 560, x, 566), fill=tuple(round(p + (q - p) * u) for p, q in zip(a, b)))
    out = ROOT / f"docs/assets/og-{lang}.png"
    im.save(out, optimize=True)
    print(out)


for lang in TEXT:
    make(lang)
