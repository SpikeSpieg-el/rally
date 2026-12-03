"""Генерирует текстуры для уютного гаража-шоурума (scenes/garage_showroom.tscn).

Идея: бокс должен выглядеть не как профессиональный гоночный гараж, а как
«свой» гараж в кооперативе — кирпич, вагонка, ковёр на стене, старый
календарь, фотографии, окно с вечерним небом. Фотоматериалов в репозитории
нет, поэтому всё считается процедурно (бесшовный value-noise + рисование
через Pillow). Картинки детерминированы (фиксированный seed): повторный
запуск даёт те же файлы.

Запуск:  python3 tools/make_garage_textures.py

Зависимости: numpy, pillow. Для надписей на плакатах берётся DejaVu из
matplotlib (кириллица); без него — встроенный шрифт Pillow.

Результат: textures/garage/*.png (+ .import рядом), материалы на их основе
лежат в materials/garage/*.tres.
"""

import hashlib
import math
import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "textures", "garage")
SEED = 20261202

UID_CHARS = "abcdefghijklmnopqrstuvwxyz0123456789"
UID_BASE = 36
UID_SALT = 0x5EED17


def godot_uid(text: str) -> str:
    """Детерминированный uid:// (тот же приём, что в make_prop_textures.py)."""
    value = (int(hashlib.md5(text.encode("utf-8")).hexdigest()[:15], 16) ^ UID_SALT) % (2 ** 62)
    chars = ""
    while value:
        chars = UID_CHARS[value % UID_BASE] + chars
        value //= UID_BASE
    return "uid://" + chars


# ------------------------------------------------------------------ шум

def value_noise(rng, w: int, h: int, fx: int, fy: int) -> np.ndarray:
    """Бесшовный value-noise размера h×w с fx×fy ячейками сетки."""
    grid = rng.random((fy, fx), dtype=np.float32)

    def axis(size, freq):
        t = np.arange(size, dtype=np.float32) * float(freq) / float(size)
        i0 = np.floor(t).astype(np.int32) % freq
        f = t - np.floor(t)
        f = f * f * (3.0 - 2.0 * f)
        return i0, (i0 + 1) % freq, f

    x0, x1, tx = axis(w, fx)
    y0, y1, ty = axis(h, fy)
    a = grid[np.ix_(y0, x0)]
    b = grid[np.ix_(y0, x1)]
    c = grid[np.ix_(y1, x0)]
    d = grid[np.ix_(y1, x1)]
    tx = tx[None, :]
    ty = ty[:, None]
    top = a + (b - a) * tx
    bottom = c + (d - c) * tx
    return top + (bottom - top) * ty


def fbm(rng, w: int, h: int, freq: int, octaves: int = 4, gain: float = 0.5, aspect: float = 1.0) -> np.ndarray:
    total = np.zeros((h, w), dtype=np.float32)
    amp = 1.0
    norm = 0.0
    for _ in range(octaves):
        fx = max(1, freq)
        fy = max(1, int(round(freq * aspect)))
        total += value_noise(rng, w, h, fx, fy) * amp
        norm += amp
        amp *= gain
        freq *= 2
    return total / norm


def ramp(value, low, high):
    low = np.asarray(low, dtype=np.float32)
    high = np.asarray(high, dtype=np.float32)
    t = np.clip(value, 0.0, 1.0)[..., None]
    return low + (high - low) * t


def mix(a, b, t):
    if not isinstance(t, np.ndarray):
        t = np.full(a.shape[:2], float(t), dtype=np.float32)
    t = np.clip(t, 0.0, 1.0)[..., None]
    return a + (b - a) * t


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def to_image(rgb: np.ndarray) -> Image.Image:
    return Image.fromarray(np.clip(rgb * 255.0, 0, 255).astype(np.uint8), mode="RGB")


def to_array(img: Image.Image) -> np.ndarray:
    return np.asarray(img.convert("RGB"), dtype=np.float32) / 255.0


def normal_from_height(height: np.ndarray, strength: float) -> np.ndarray:
    """Карта нормалей (OpenGL, +Y вверх) из бесшовной карты высот."""
    dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * strength
    dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * strength
    nx = -dx
    ny = dy
    nz = np.ones_like(height)
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    n = np.stack([nx / length, ny / length, nz / length], axis=-1)
    return n * 0.5 + 0.5


_FONT_CACHE = {}


def font(size: int, bold: bool = True):
    key = (size, bold)
    if key in _FONT_CACHE:
        return _FONT_CACHE[key]
    candidates = []
    try:
        import matplotlib  # noqa: WPS433 — только ради пути к DejaVu
        base = os.path.join(os.path.dirname(matplotlib.__file__), "mpl-data", "fonts", "ttf")
        candidates.append(os.path.join(base, "DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"))
    except ImportError:
        pass
    candidates += [
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    ]
    result = None
    for path in candidates:
        if os.path.exists(path):
            result = ImageFont.truetype(path, size)
            break
    if result is None:
        result = ImageFont.load_default(size=size)
    _FONT_CACHE[key] = result
    return result


def centered_text(draw, cx, y, text, fnt, fill, stroke=0, stroke_fill=None):
    box = draw.textbbox((0, 0), text, font=fnt, stroke_width=stroke)
    w = box[2] - box[0]
    draw.text((cx - w / 2 - box[0], y), text, font=fnt, fill=fill,
              stroke_width=stroke, stroke_fill=stroke_fill)


# ------------------------------------------------------------------ бесшовные

def tex_floor_concrete(rng):
    """Крашеный бетонный пол: тёплый серо-бежевый, швы плит, пятна масла."""
    s = 512
    base = fbm(rng, s, s, 4, 5)
    fine = fbm(rng, s, s, 64, 2)
    rgb = ramp(base * 0.7 + fine * 0.3, (0.30, 0.28, 0.25), (0.52, 0.49, 0.44))
    # Протёртая краска: местами проступает серый бетон.
    worn = smoothstep(0.58, 0.72, fbm(rng, s, s, 6, 5))
    rgb = mix(rgb, ramp(fine, (0.33, 0.33, 0.32), (0.45, 0.45, 0.44)), worn * 0.8)
    # Масляные пятна.
    oil = smoothstep(0.66, 0.8, fbm(rng, s, s, 3, 5))
    rgb = mix(rgb, np.array([0.12, 0.11, 0.10], dtype=np.float32) * np.ones_like(rgb), oil * 0.55)
    # Крапинки.
    speck = rng.random((s, s)) > 0.996
    rgb[speck] *= 0.55
    # Швы плит (по краю тайла и посередине → плита 1/2 тайла).
    y, x = np.mgrid[0:s, 0:s]
    seam = np.minimum(np.abs((x % 256) - 0.5), np.abs((y % 256) - 0.5))
    rgb *= (0.62 + 0.38 * smoothstep(0.0, 2.5, seam))[..., None]
    return rgb


def _brick_layout(s, rows, cols):
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    row_h = s / rows
    row = np.floor(y / row_h).astype(np.int32)
    shift = (row % 2) * 0.5
    bx = x / (s / cols) + shift
    col = np.floor(bx).astype(np.int32) % cols
    fx = bx - np.floor(bx)
    fy = y / row_h - row
    return row, col, fx, fy


def tex_brick_wall(rng, want_height=False):
    """Красный кирпич со следами побелки, тёплый и неровный."""
    s = 512
    rows, cols = 24, 8
    row, col, fx, fy = _brick_layout(s, rows, cols)
    tone = rng.random((rows, cols)).astype(np.float32)
    burnt = (rng.random((rows, cols)) > 0.85).astype(np.float32)
    t = tone[row, col]
    b = burnt[row, col]
    noise = fbm(rng, s, s, 16, 4)
    rgb = ramp(t * 0.6 + noise * 0.4, (0.38, 0.14, 0.08), (0.66, 0.30, 0.17))
    rgb = mix(rgb, ramp(noise, (0.20, 0.09, 0.06), (0.34, 0.16, 0.10)), b * 0.75)
    # Растворный шов: по горизонтали ~2 px, по вертикали ~3 px.
    mortar_y = np.minimum(fy, 1.0 - fy) * (s / rows)
    mortar_x = np.minimum(fx, 1.0 - fx) * (s / cols)
    edge = np.minimum(mortar_y / 1.6, mortar_x / 2.4)
    brick_mask = smoothstep(0.7, 1.3, edge)
    mortar = ramp(fbm(rng, s, s, 32, 3), (0.50, 0.47, 0.42), (0.68, 0.65, 0.58))
    rgb = mix(mortar, rgb, brick_mask)
    # Сколы и тёмная грязь у пола (низ тайла не трогаем — тайл бесшовный).
    chips = smoothstep(0.72, 0.8, fbm(rng, s, s, 24, 3)) * brick_mask
    rgb = mix(rgb, mortar * 0.85, chips * 0.7)
    # Побелка, которую когда-то пытались отмыть.
    white = smoothstep(0.55, 0.75, fbm(rng, s, s, 3, 5))
    rgb = mix(rgb, np.full_like(rgb, 0.80), white * 0.35)
    if want_height:
        return brick_mask * (0.8 + 0.2 * noise) - chips * 0.4
    return rgb


def tex_brick_wall_normal(rng):
    height = tex_brick_wall(rng, want_height=True)
    return normal_from_height(height.astype(np.float32), 2.2)


def _boards(rng, s, count, vertical=True):
    """Индексы досок и координата внутри доски."""
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    across = x if vertical else y
    along = y if vertical else x
    width = s / count
    idx = np.floor(across / width).astype(np.int32)
    f = across / width - idx
    return idx, f, along


def _grain(rng, s, vertical, freq_along=2, freq_across=48):
    """Древесные волокна: шум, растянутый вдоль доски."""
    if vertical:
        n = fbm(rng, s, s, freq_across, 3, aspect=freq_along / freq_across)
    else:
        n = fbm(rng, s, s, freq_along, 3, aspect=freq_across / freq_along)
    return n


def tex_wood_paneling(rng):
    """Вагонка «под лак»: медовые вертикальные доски с пазом."""
    s = 512
    count = 6
    idx, f, along = _boards(rng, s, count, vertical=True)
    tone = rng.random(count).astype(np.float32)[idx]
    grain = _grain(rng, s, True, 3, 64)
    rings = np.sin((grain * 9.0 + tone * 5.0) * math.pi) * 0.5 + 0.5
    rgb = ramp(tone * 0.35 + rings * 0.35 + grain * 0.3, (0.48, 0.28, 0.12), (0.80, 0.55, 0.28))
    # Сучки.
    knots = np.zeros((s, s), dtype=np.float32)
    yy, xx = np.mgrid[0:s, 0:s].astype(np.float32)
    for _ in range(7):
        cx, cy = rng.random() * s, rng.random() * s
        r = 4 + rng.random() * 6
        dx = np.minimum(np.abs(xx - cx), s - np.abs(xx - cx))
        dy = np.minimum(np.abs(yy - cy), s - np.abs(yy - cy)) * 0.6
        knots = np.maximum(knots, 1.0 - smoothstep(r * 0.5, r * 1.6, np.sqrt(dx * dx + dy * dy)))
    rgb = mix(rgb, np.array([0.30, 0.15, 0.06], dtype=np.float32) * np.ones_like(rgb), knots * 0.8)
    # Паз между досками и лёгкая фаска.
    groove = np.minimum(f, 1.0 - f) * (s / count)
    rgb *= (0.35 + 0.65 * smoothstep(0.5, 3.5, groove))[..., None]
    rgb *= (0.92 + 0.08 * smoothstep(0.0, 0.5, f))[..., None]
    return rgb


def tex_wood_workbench(rng):
    """Старый верстак: тёмные горизонтальные доски, царапины, пятна."""
    s = 512
    count = 5
    idx, f, along = _boards(rng, s, count, vertical=False)
    tone = rng.random(count).astype(np.float32)[idx]
    grain = _grain(rng, s, False, 2, 56)
    rings = np.sin((grain * 7.0 + tone * 3.0) * math.pi) * 0.5 + 0.5
    rgb = ramp(tone * 0.3 + rings * 0.3 + grain * 0.4, (0.20, 0.12, 0.07), (0.45, 0.30, 0.17))
    stains = smoothstep(0.6, 0.78, fbm(rng, s, s, 4, 5))
    rgb = mix(rgb, rgb * 0.45, stains)
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    for _ in range(160):
        x0, y0 = rng.random() * s, rng.random() * s
        ang = rng.normal(0.0, 0.25)
        length = 6 + rng.random() * 40
        x1 = x0 + math.cos(ang) * length
        y1 = y0 + math.sin(ang) * length
        c = int(120 + rng.random() * 60)
        draw.line((x0, y0, x1, y1), fill=(c, int(c * 0.78), int(c * 0.55)), width=1)
    # Пара кружков от банок с краской.
    for _ in range(3):
        cx, cy, r = rng.random() * s, rng.random() * s, 20 + rng.random() * 18
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=(40, 28, 20), width=3)
    rgb = to_array(img)
    gap = np.minimum(f, 1.0 - f) * (s / count)
    rgb *= (0.3 + 0.7 * smoothstep(0.4, 2.5, gap))[..., None]
    return rgb


def tex_pegboard(rng):
    """Перфорированная ДВП: тёплый коричневый, сетка отверстий."""
    s = 512
    rgb = ramp(fbm(rng, s, s, 24, 4), (0.42, 0.29, 0.17), (0.58, 0.42, 0.26))
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    step = 512 / 20
    dx = (x % step) - step / 2
    dy = (y % step) - step / 2
    d = np.sqrt(dx * dx + dy * dy)
    hole = 1.0 - smoothstep(3.0, 4.6, d)
    rim = smoothstep(3.6, 5.0, d) * (1.0 - smoothstep(5.0, 6.2, d))
    rgb *= (1.0 - rim * 0.12)[..., None]
    rgb = mix(rgb, np.full_like(rgb, 0.05), hole)
    return rgb


def tex_cardboard(rng):
    """Картонная коробка: гофра, скотч, надпись маркером."""
    s = 512
    rgb = ramp(fbm(rng, s, s, 8, 5), (0.55, 0.40, 0.24), (0.72, 0.56, 0.36))
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    rgb *= (0.97 + 0.03 * np.sin(x * 2 * math.pi / 8.0))[..., None]
    tape = (np.abs(y - s / 2) < 30).astype(np.float32)
    rgb = mix(rgb, ramp(fbm(rng, s, s, 32, 2), (0.70, 0.58, 0.40), (0.82, 0.70, 0.52)), tape * 0.8)
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    draw.text((40, 60), "ЗАПЧАСТИ", font=font(54), fill=(40, 30, 24))
    draw.text((250, 380), "НЕ КАНТОВАТЬ", font=font(28, bold=False), fill=(150, 30, 24))
    draw.text((60, 380), "↑↑", font=font(70), fill=(40, 30, 24))
    return to_array(img)


# ------------------------------------------------------------------ ковры

def _ornament(u, v):
    """Симметричный «восточный» узор в координатах -1..1."""
    r = np.sqrt(u * u + v * v)
    a = np.arctan2(v, u)
    petals = np.cos(a * 8.0) * 0.5 + 0.5
    rosette = smoothstep(0.02, 0.0, np.abs(r - (0.35 + 0.12 * petals)) - 0.03)
    diamond = np.abs(u) + np.abs(v)
    rhomb = smoothstep(0.03, 0.0, np.abs(diamond - 0.8) - 0.025)
    dots = smoothstep(0.06, 0.03, np.sqrt((np.abs(u) - 0.55) ** 2 + (np.abs(v) - 0.55) ** 2))
    core = smoothstep(0.2, 0.17, r)
    return rosette, rhomb, dots, core


def tex_rug_wall(rng):
    """Тот самый ковёр на стене: бордовый, с медальоном и каймой."""
    w, h = 512, 768
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    u = (x / w) * 2.0 - 1.0
    v = (y / h) * 2.0 - 1.0
    burgundy = np.array([0.45, 0.06, 0.07], dtype=np.float32)
    navy = np.array([0.08, 0.10, 0.25], dtype=np.float32)
    cream = np.array([0.88, 0.80, 0.62], dtype=np.float32)
    gold = np.array([0.82, 0.58, 0.20], dtype=np.float32)
    green = np.array([0.12, 0.30, 0.20], dtype=np.float32)
    rgb = np.ones((h, w, 3), dtype=np.float32) * burgundy
    # Кайма.
    edge = np.minimum(np.minimum(x, w - 1 - x), np.minimum(y, h - 1 - y))
    border = (edge < 58).astype(np.float32)
    inner_line = ((edge > 62) & (edge < 68)).astype(np.float32)
    rgb = mix(rgb, np.ones_like(rgb) * navy, border)
    rgb = mix(rgb, np.ones_like(rgb) * gold, inner_line)
    # Узор каймы: ромбики вдоль периметра.
    along = np.where(np.minimum(x, w - 1 - x) < np.minimum(y, h - 1 - y), y, x)
    zig = np.abs(((along / 24.0) % 2.0) - 1.0) * 40.0 + 9
    rgb = mix(rgb, np.ones_like(rgb) * cream, border * smoothstep(3.0, 1.0, np.abs(edge - zig)))
    rgb = mix(rgb, np.ones_like(rgb) * gold,
              border * smoothstep(5.0, 2.0, np.abs(edge - 29.0)) * (np.sin(along / 6.0) > 0))
    # Центральный медальон (по вертикали вытянут).
    mu, mv = u * 1.6, v * 1.05
    rosette, rhomb, dots, core = _ornament(mu, mv)
    field = 1.0 - border
    medallion = smoothstep(0.92, 0.88, np.abs(mu) + np.abs(mv)) * field
    rgb = mix(rgb, np.ones_like(rgb) * navy, medallion * 0.9)
    rgb = mix(rgb, np.ones_like(rgb) * cream, rosette * field)
    rgb = mix(rgb, np.ones_like(rgb) * gold, rhomb * field)
    rgb = mix(rgb, np.ones_like(rgb) * gold, core * field)
    # Мелкий повторяющийся узор поля.
    pu = ((x / 64.0) % 1.0) * 2 - 1
    pv = ((y / 64.0) % 1.0) * 2 - 1
    small = smoothstep(0.12, 0.06, np.abs(np.abs(pu) + np.abs(pv) - 0.5))
    rgb = mix(rgb, np.ones_like(rgb) * green, small * field * (1.0 - medallion) * 0.8)
    # Угловые четверти медальона.
    for cu, cv in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
        cu_ = (u - cu * 0.78) * 2.6
        cv_ = (v - cv * 0.83) * 2.0
        r2, rh2, _d, c2 = _ornament(cu_, cv_)
        rgb = mix(rgb, np.ones_like(rgb) * cream, r2 * field)
        rgb = mix(rgb, np.ones_like(rgb) * gold, c2 * field)
    # Ворс и выцветание.
    pile = fbm(rng, w, h, 128, 2, aspect=1.5)
    rgb *= (0.85 + 0.25 * pile)[..., None]
    fade = fbm(rng, w, h, 3, 4, aspect=1.5)
    rgb = mix(rgb, rgb * 0.8 + 0.12, fade * 0.35)
    return rgb


def tex_rug_floor(rng):
    """Домотканая полосатая дорожка (бесшовна по длине)."""
    s = 512
    palette = np.array([
        [0.62, 0.18, 0.14], [0.86, 0.78, 0.60], [0.20, 0.32, 0.50], [0.86, 0.78, 0.60],
        [0.78, 0.55, 0.20], [0.30, 0.44, 0.28], [0.86, 0.78, 0.60], [0.55, 0.30, 0.45],
    ], dtype=np.float32)
    y, x = np.mgrid[0:s, 0:s].astype(np.float32)
    widths = rng.integers(10, 42, 40)
    bands = np.zeros(s, dtype=np.int32)
    pos = 0
    k = 0
    while pos < s:
        wdt = int(widths[k % len(widths)])
        bands[pos:pos + wdt] = k % len(palette)
        pos += wdt
        k += 1
    rgb = palette[bands][:, None, :] * np.ones((s, s, 1), dtype=np.float32)
    # Тряпичное плетение: каждая «нить» чуть разного тона.
    weave = value_noise(rng, s, s, 128, 128)
    knit = (np.sin(x * math.pi / 3.0) * np.sin(y * math.pi / 3.0)) * 0.5 + 0.5
    rgb *= (0.78 + 0.18 * weave + 0.1 * knit)[..., None]
    rgb *= (0.9 + 0.15 * fbm(rng, s, s, 4, 4))[..., None]
    return rgb


# ------------------------------------------------------------------ картинки

def _sky(h, w, top, mid, bottom, horizon=0.75):
    t = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
    top = np.asarray(top, dtype=np.float32)
    mid = np.asarray(mid, dtype=np.float32)
    bottom = np.asarray(bottom, dtype=np.float32)
    a = np.clip(t / horizon, 0, 1)[..., None]
    b = np.clip((t - horizon) / (1 - horizon), 0, 1)[..., None]
    upper = top + (mid - top) * a
    return (upper + (bottom - mid) * b) * np.ones((h, w, 1), dtype=np.float32)


def _ridge(rng, w, base, amp, freq):
    xs = np.arange(w, dtype=np.float32)
    n = value_noise(rng, w, 1, freq, 1)[0] * 0.65 + value_noise(rng, w, 1, freq * 3, 1)[0] * 0.35
    return base - n * amp + np.sin(xs / w * math.pi * 2.0) * 0.0


def tex_poster_rally(rng):
    """Ретро-плакат «Ралли» в духе 80-х: закат, горы, силуэт машины."""
    w, h = 512, 720
    rgb = _sky(h, w, (0.98, 0.83, 0.50), (0.96, 0.45, 0.22), (0.55, 0.16, 0.20), horizon=0.62)
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    # Солнце с полосами.
    cx, cy, r = w / 2, 350, 150
    draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 226, 120))
    for i, gap in enumerate((6, 9, 12, 16)):
        yy = cy + 30 + i * 30
        draw.rectangle((cx - r, yy, cx + r, yy + gap), fill=(240, 110, 60))
    # Горы.
    for layer, (base, amp, col) in enumerate(((470, 140, (120, 40, 70)), (520, 90, (70, 26, 52)))):
        ridge = _ridge(rng, w, base, amp, 5 + layer * 2)
        pts = [(0, h)] + [(x, float(ridge[x])) for x in range(0, w, 4)] + [(w, h)]
        draw.polygon(pts, fill=col)
    # Дорога и машина.
    draw.polygon([(w * 0.42, 560), (w * 0.58, 560), (w, h), (0, h)], fill=(40, 18, 34))
    draw.line([(w / 2, 570), (w / 2, h)], fill=(250, 200, 90), width=4)
    car = [(150, 610), (175, 575), (230, 560), (300, 560), (345, 585), (375, 592), (378, 615), (150, 618)]
    draw.polygon(car, fill=(235, 225, 200))
    draw.polygon([(185, 578), (232, 566), (296, 566), (330, 586)], fill=(60, 40, 60))
    for wx in (195, 330):
        draw.ellipse((wx - 20, 600, wx + 20, 640), fill=(18, 10, 18))
    # Пыль за машиной.
    for i in range(18):
        px = 120 - i * 6 + rng.random() * 20
        py = 600 + rng.random() * 30
        pr = 10 + i * 1.5
        draw.ellipse((px - pr, py - pr, px + pr, py + pr), fill=(200, 120, 100))
    # Надписи.
    centered_text(draw, w / 2, 40, "РАЛЛИ", font(110), (255, 246, 220), 5, (120, 30, 40))
    centered_text(draw, w / 2, 165, "ЛЕСНЫЕ ДОРОГИ · 1986", font(26), (110, 30, 40))
    img = img.filter(ImageFilter.GaussianBlur(0.6))
    rgb = to_array(img)
    # Бумага: выцветание и сгибы.
    rgb = mix(rgb, np.full_like(rgb, 0.92), fbm(rng, w, h, 4, 4) * 0.18)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    fold = np.exp(-((y - h / 2) ** 2) / 6.0) * 0.12 + np.exp(-((x - w / 2) ** 2) / 6.0) * 0.08
    rgb = rgb * (1.0 - fold[..., None]) + fold[..., None] * 0.9
    return rgb


def tex_poster_map(rng):
    """Старая туристическая карта области с маршрутом, обведённым ручкой."""
    w, h = 720, 512
    paper = ramp(fbm(rng, w, h, 6, 4), (0.82, 0.76, 0.60), (0.94, 0.90, 0.76))
    land = fbm(rng, w, h, 3, 5)
    rgb = mix(paper, paper * np.array([0.78, 0.92, 0.72], dtype=np.float32), smoothstep(0.45, 0.55, land))
    rgb = mix(rgb, paper * np.array([0.65, 0.80, 0.95], dtype=np.float32), smoothstep(0.30, 0.25, land))
    # Изолинии.
    contour = np.abs(((land * 18.0) % 1.0) - 0.5)
    rgb = mix(rgb, rgb * 0.7, smoothstep(0.06, 0.0, contour - 0.44) * 0.5)
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    for gx in range(0, w, 90):
        draw.line([(gx, 0), (gx, h)], fill=(150, 130, 110), width=1)
    for gy in range(0, h, 90):
        draw.line([(0, gy), (w, gy)], fill=(150, 130, 110), width=1)
    # Дороги.
    for _ in range(6):
        pts = []
        x0, y0 = rng.random() * w, rng.random() * h
        for _k in range(8):
            pts.append((x0, y0))
            x0 += rng.normal(0, 70)
            y0 += rng.normal(0, 70)
        draw.line(pts, fill=(200, 120, 60), width=3, joint="curve")
    # Маршрут спецучастка — красной ручкой.
    pts = []
    x0, y0 = 90.0, 400.0
    for _k in range(22):
        pts.append((x0, y0))
        x0 += 24 + rng.random() * 8
        y0 += rng.normal(-6, 22)
    draw.line(pts, fill=(190, 20, 30), width=5, joint="curve")
    draw.ellipse((pts[0][0] - 12, pts[0][1] - 12, pts[0][0] + 12, pts[0][1] + 12), outline=(190, 20, 30), width=4)
    draw.text((pts[0][0] - 30, pts[0][1] + 16), "СТАРТ", font=font(20), fill=(190, 20, 30))
    draw.text((pts[-1][0] - 40, pts[-1][1] - 40), "ФИНИШ", font=font(20), fill=(190, 20, 30))
    draw.text((24, 18), "СХЕМА ЛЕСНЫХ ДОРОГ", font=font(30), fill=(70, 50, 40))
    draw.text((24, 54), "масштаб 1:50 000", font=font(18, bold=False), fill=(90, 70, 60))
    return to_array(img)


MONTH_DAYS = 31
MONTH_FIRST_WEEKDAY = 1  # декабрь 2026 начинается со вторника (пн = 0)


def tex_calendar(rng):
    """Настенный календарь «Декабрь 2026» с зимним пейзажем сверху."""
    w, h = 384, 576
    img = Image.new("RGB", (w, h), (238, 232, 216))
    draw = ImageDraw.Draw(img)
    # Картинка: зимний лес и домик.
    pic_h = 250
    sky = _sky(pic_h, w - 40, (0.55, 0.68, 0.88), (0.90, 0.78, 0.74), (0.95, 0.95, 0.98), horizon=0.7)
    pic = to_image(sky)
    pd = ImageDraw.Draw(pic)
    ridge = _ridge(rng, w - 40, 190, 50, 4)
    pd.polygon([(0, pic_h)] + [(x, float(ridge[x])) for x in range(0, w - 40, 4)] + [(w - 40, pic_h)], fill=(225, 232, 245))
    for _ in range(26):
        tx = rng.random() * (w - 40)
        ty = 150 + rng.random() * 80
        th = 30 + rng.random() * 50
        pd.polygon([(tx, ty - th), (tx - th * 0.3, ty), (tx + th * 0.3, ty)], fill=(30, 70, 55))
        pd.polygon([(tx, ty - th * 0.8), (tx - th * 0.18, ty - th * 0.45), (tx + th * 0.18, ty - th * 0.45)], fill=(240, 244, 250))
    pd.rectangle((200, 170, 260, 215), fill=(120, 60, 40))
    pd.polygon([(192, 172), (230, 140), (268, 172)], fill=(240, 244, 250))
    pd.rectangle((222, 185, 238, 200), fill=(255, 210, 110))
    img.paste(pic, (20, 20))
    centered_text(draw, w / 2, 285, "ДЕКАБРЬ 2026", font(34), (160, 30, 30))
    names = ["ПН", "ВТ", "СР", "ЧТ", "ПТ", "СБ", "ВС"]
    cell_w = (w - 40) / 7
    for i, n in enumerate(names):
        col = (160, 30, 30) if i >= 5 else (60, 50, 45)
        centered_text(draw, 20 + cell_w * (i + 0.5), 336, n, font(18), col)
    day = 1
    row = 0
    col = MONTH_FIRST_WEEKDAY
    while day <= MONTH_DAYS:
        cx = 20 + cell_w * (col + 0.5)
        cy = 368 + row * 38
        color = (160, 30, 30) if col >= 5 else (40, 35, 30)
        centered_text(draw, cx, cy, str(day), font(22, bold=False), color)
        if day == 2:  # «сегодня» обведено ручкой
            draw.ellipse((cx - 20, cy - 6, cx + 20, cy + 30), outline=(30, 60, 160), width=3)
        col += 1
        if col == 7:
            col = 0
            row += 1
        day += 1
    draw.text((26, h - 34), "ТО — не забыть!", font=font(18, bold=False), fill=(30, 60, 160))
    rgb = to_array(img)
    rgb *= (0.92 + 0.08 * fbm(rng, w, h, 6, 3))[..., None]
    return rgb


def _photo(rng, w, h, scene):
    border = 14
    img = Image.new("RGB", (w, h), (245, 242, 232))
    pw, ph = w - border * 2, h - border * 2 - 30
    if scene == "forest":
        sky = _sky(ph, pw, (0.55, 0.72, 0.90), (0.85, 0.88, 0.85), (0.35, 0.30, 0.22), horizon=0.55)
    else:
        sky = _sky(ph, pw, (0.25, 0.42, 0.70), (0.95, 0.70, 0.45), (0.30, 0.26, 0.24), horizon=0.6)
    pic = to_image(sky)
    pd = ImageDraw.Draw(pic)
    if scene == "forest":
        for _ in range(30):
            tx = rng.random() * pw
            th = 50 + rng.random() * 80
            pd.polygon([(tx, ph * 0.55 - th), (tx - th * 0.25, ph * 0.62), (tx + th * 0.25, ph * 0.62)], fill=(30, 60, 40))
        pd.polygon([(pw * 0.45, ph * 0.6), (pw * 0.55, ph * 0.6), (pw * 0.95, ph), (pw * 0.05, ph)], fill=(120, 95, 70))
        car_col = (200, 30, 30)
    else:
        ridge = _ridge(rng, pw, ph * 0.62, 40, 4)
        pd.polygon([(0, ph)] + [(x, float(ridge[x])) for x in range(0, pw, 3)] + [(pw, ph)], fill=(60, 50, 60))
        pd.ellipse((pw * 0.7, ph * 0.3, pw * 0.7 + 34, ph * 0.3 + 34), fill=(255, 230, 160))
        car_col = (230, 230, 225)
    # Машина на фото (простая, как с мыльницы).
    cx, cy = pw * 0.5, ph * 0.8
    pd.polygon([(cx - 60, cy), (cx - 50, cy - 22), (cx - 20, cy - 34), (cx + 25, cy - 34),
                (cx + 50, cy - 18), (cx + 62, cy - 14), (cx + 62, cy + 4), (cx - 60, cy + 4)], fill=car_col)
    pd.polygon([(cx - 15, cy - 30), (cx + 20, cy - 30), (cx + 38, cy - 18), (cx - 30, cy - 18)], fill=(70, 90, 110))
    for wx in (cx - 36, cx + 38):
        pd.ellipse((wx - 11, cy - 6, wx + 11, cy + 16), fill=(20, 20, 20))
    pic = pic.filter(ImageFilter.GaussianBlur(0.9))
    img.paste(pic, (border, border))
    draw = ImageDraw.Draw(img)
    caption = "Карелия, 2019" if scene == "forest" else "Первый выезд"
    draw.text((border + 4, h - border - 26), caption, font=font(18, bold=False), fill=(40, 50, 120))
    rgb = to_array(img)
    # Тёплый «плёночный» сдвиг и виньетка.
    rgb = rgb * np.array([1.03, 0.98, 0.88], dtype=np.float32)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    vig = ((x / w - 0.5) ** 2 + (y / h - 0.5) ** 2)
    rgb *= (1.0 - vig * 0.35)[..., None]
    return rgb


def tex_photo_forest(rng):
    return _photo(rng, 320, 384, "forest")


def tex_photo_sunset(rng):
    return _photo(rng, 320, 384, "sunset")


def tex_window_view(rng):
    """Вид из окна: вечернее небо, крыши гаражного кооператива, берёзы."""
    w, h = 512, 384
    rgb = _sky(h, w, (0.10, 0.14, 0.32), (0.85, 0.48, 0.30), (0.95, 0.70, 0.45), horizon=0.78)
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    # Звёзды и луна.
    for _ in range(40):
        sx, sy = rng.random() * w, rng.random() * h * 0.4
        b = int(160 + rng.random() * 90)
        draw.point((sx, sy), fill=(b, b, b))
    draw.ellipse((380, 50, 420, 90), fill=(250, 240, 210))
    draw.ellipse((392, 46, 432, 86), fill=(36, 44, 92))
    # Дальние многоэтажки с окнами.
    x = 0
    while x < w:
        bw = 40 + rng.random() * 60
        bh = 60 + rng.random() * 90
        top = 300 - bh
        draw.rectangle((x, top, x + bw, 320), fill=(42, 34, 52))
        for wy in range(int(top) + 8, 300, 14):
            for wx in range(int(x) + 6, int(x + bw) - 6, 12):
                if rng.random() > 0.72:
                    draw.rectangle((wx, wy, wx + 5, wy + 7), fill=(255, 200, 110))
        x += bw + 6
    # Берёзы.
    for _ in range(4):
        bx = rng.random() * w
        draw.line([(bx, h), (bx + rng.normal(0, 6), 180)], fill=(205, 200, 190), width=5)
        for _k in range(20):
            lx = bx + rng.normal(0, 26)
            ly = 170 + rng.random() * 90
            draw.ellipse((lx - 10, ly - 7, lx + 10, ly + 7), fill=(30, 38, 34))
    # Крыши гаражей напротив.
    draw.rectangle((0, 310, w, h), fill=(28, 26, 32))
    for gx in range(0, w, 96):
        draw.rectangle((gx + 8, 322, gx + 88, h), fill=(52, 48, 54))
        draw.line([(gx + 48, 322), (gx + 48, h)], fill=(30, 28, 34), width=2)
    draw.ellipse((300, 300, 316, 316), fill=(255, 220, 140))  # фонарь над воротами
    img = img.filter(ImageFilter.GaussianBlur(0.8))
    return to_array(img)


def tex_radio_front(rng):
    """Лицевая панель старого лампового приёмника."""
    w, h = 512, 320
    rgb = ramp(_grain(rng, 512, False, 2, 40)[:h, :w], (0.30, 0.16, 0.08), (0.50, 0.30, 0.15))
    img = to_image(rgb)
    draw = ImageDraw.Draw(img)
    # Ткань динамика.
    draw.rounded_rectangle((30, 30, 300, 290), radius=20, fill=(190, 165, 120))
    for gx in range(36, 296, 6):
        draw.line([(gx, 36), (gx, 284)], fill=(160, 135, 95), width=2)
    # Шкала.
    draw.rounded_rectangle((320, 40, 490, 170), radius=10, fill=(235, 210, 150))
    for i, band in enumerate(("ДВ", "СВ", "КВ", "УКВ")):
        yy = 52 + i * 28
        draw.text((328, yy), band, font=font(16), fill=(80, 40, 20))
        for t in range(370, 480, 10):
            draw.line([(t, yy + 8), (t, yy + 14)], fill=(80, 40, 20), width=1)
    draw.line([(430, 46), (430, 165)], fill=(190, 30, 20), width=3)
    # Ручки.
    for kx in (360, 450):
        draw.ellipse((kx - 26, 200, kx + 26, 252), fill=(40, 30, 24))
        draw.ellipse((kx - 18, 208, kx + 18, 244), fill=(70, 55, 45))
    draw.text((330, 268), "ВЭФ", font=font(28), fill=(220, 190, 120))
    return to_array(img)


def tex_license_plate(rng):
    """Старый номер на стене «на память»."""
    w, h = 512, 112
    img = Image.new("RGB", (w, h), (236, 236, 228))
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle((4, 4, w - 4, h - 4), radius=10, outline=(20, 20, 20), width=5)
    draw.text((22, 16), "Р 768 АЛ", font=font(64), fill=(20, 20, 20))
    draw.line([(410, 8), (410, h - 8)], fill=(20, 20, 20), width=4)
    draw.text((428, 14), "77", font=font(48), fill=(20, 20, 20))
    draw.text((432, 70), "RUS", font=font(18), fill=(20, 20, 20))
    rgb = to_array(img)
    rust = smoothstep(0.62, 0.8, fbm(rng, w, h, 8, 4, aspect=0.25))
    rgb = mix(rgb, np.ones_like(rgb) * np.array([0.45, 0.25, 0.12], dtype=np.float32), rust * 0.6)
    return rgb


# ------------------------------------------------------------------ запись

def save(name: str, rgb: np.ndarray, normal_map: bool = False) -> None:
    path = os.path.join(OUT_DIR, name + ".png")
    to_image(rgb).save(path, optimize=True)
    print("  %-22s %dx%d" % (name + ".png", rgb.shape[1], rgb.shape[0]))
    write_import(name, normal_map)


def write_import(name: str, normal_map: bool) -> None:
    res_path = "res://textures/garage/%s.png" % name
    digest = hashlib.md5(res_path.encode("utf-8")).hexdigest()
    body = IMPORT_TEMPLATE.format(uid=godot_uid(res_path), md5=digest, res_path=res_path,
                                  name=name, normal=1 if normal_map else 0)
    with open(os.path.join(OUT_DIR, name + ".png.import"), "w", encoding="utf-8") as handle:
        handle.write(body)


IMPORT_TEMPLATE = """[remap]

importer="texture"
type="CompressedTexture2D"
uid="{uid}"
path.s3tc="res://.godot/imported/{name}.png-{md5}.s3tc.ctex"
metadata={{
"imported_formats": ["s3tc_bptc"],
"vram_texture": true
}}

[deps]

source_file="{res_path}"
dest_files=["res://.godot/imported/{name}.png-{md5}.s3tc.ctex"]

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/uastc_level=0
compress/rdo_quality_loss=0.0
compress/hdr_compression=1
compress/normal_map={normal}
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
roughness/src_normal=""
process/channel_remap/red=0
process/channel_remap/green=1
process/channel_remap/blue=2
process/channel_remap/alpha=3
process/fix_alpha_border=true
process/premult_alpha=false
process/normal_map_invert_y=false
process/hdr_as_srgb=false
process/hdr_clamp_exposure=false
process/size_limit=0
detect_3d/compress_to=0
"""


TEXTURES = [
    ("floor_concrete", tex_floor_concrete, False),
    ("brick_wall", tex_brick_wall, False),
    ("brick_wall_normal", tex_brick_wall_normal, True),
    ("wood_paneling", tex_wood_paneling, False),
    ("wood_workbench", tex_wood_workbench, False),
    ("pegboard", tex_pegboard, False),
    ("cardboard", tex_cardboard, False),
    ("rug_wall", tex_rug_wall, False),
    ("rug_floor", tex_rug_floor, False),
    ("poster_rally", tex_poster_rally, False),
    ("poster_map", tex_poster_map, False),
    ("calendar", tex_calendar, False),
    ("photo_forest", tex_photo_forest, False),
    ("photo_sunset", tex_photo_sunset, False),
    ("window_view", tex_window_view, False),
    ("radio_front", tex_radio_front, False),
    ("license_plate", tex_license_plate, False),
]


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    print("Текстуры гаража → textures/garage/")
    for index, (name, builder, is_normal) in enumerate(TEXTURES):
        # brick_wall и его нормали берут один seed — швы совпадают.
        seed_index = index - 1 if name == "brick_wall_normal" else index
        rng = np.random.default_rng(SEED + seed_index * 7919)
        save(name, builder(rng), is_normal)
    print("Готово: %d текстур." % len(TEXTURES))


if __name__ == "__main__":
    main()
