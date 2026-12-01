#!/usr/bin/env python3
"""Автор открытого мира «ПРОСЁЛОЧНАЯ»: городок + деревни + просёлки.

Старый метод строил сетку «8 продольных × 5 поперечных + кольцо» — карта
получалась квадратной и неживой. Новый метод собирает сеть из ОРГАННЫХ
образцов реальных поселений:

  * городок-эталон — Стау-на-Уолде (Котсуолдс, Англия): рыночная площадь
    на гребне холма, от неё радиально расходятся улицы (High Street,
    Sheep Street, Digbeth Street, Church Street, Park Street, Well Lane,
    Union Street, Oxford Street), задние проулки-«тюры», петля-новостройка,
    а западнее проходит Fosse Way — древняя римская дорога, длинная и
    прямая, в обход площади;
  * русские посёлки — уличная деревня Никольское (одна длинная кривая
    улица), дачный посёлок Берёзовка (кривые переулки и смещённые
    проезды), деревня Заречье у низины с петлёй и проулками, деревня
    Галкино вдоль просёлка;
  * английские хутора-грэмджи: Моджерсбери и Лоуэр-Суэлл — маленькие
    каменные петли у проездов;
  * изгородные просёлки (hedgerow lanes) со смещёнными перекрёстками и
    полевые фермерские дороги-тупички.

Каждая дорога принадлежит классу, а класс задаёт ПОКРЫТИЕ и ШИРИНУ:
городские улицы — асфальт (широко), проулки — узкий асфальт, просёлки —
гравий, фермерские дороги — узкий гравий. Классы превращаются в
route_sections трассы: движок рисует полотно с разной шириной и цветом,
физика меняет сцепление (асфальт/гравий).

Все дороги следуют единому рельефу h(x,z), поэтому на перекрёстках высоты
совпадают. После записи кривая проверяется: отклонение от замысла,
уклон, острые пересечения (< 22°) и параллельный «чулан» (две дороги,
идущие рядом дольше 60 м). Инструмент дополнительно пишет конфиг трассы
(route_sections) и пятна биомов для пространственного озеленения.

Расширение карты: добавьте дорогу в build_roads() и пятно в BIOME_SPOTS —
генераторы поселений (`market_square`, `radial`, `winding`,
`street_village`, `lollipop`) соберут остальное. Инструмент детерминирован.

Запуск:  python3 tools/author_openworld_countryside.py
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import route_kit as kit  # noqa: E402
import stage_model as model  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TRACKS = os.path.join(ROOT, "data", "tracks")
TRACK_PATH = os.path.join(TRACKS, "stage_openworld.tres")
SCENERY_PATH = os.path.join(ROOT, "data", "stage", "openworld_scenery.tres")

SEED = 20260


# ================================================================= рельеф
def terrain(x, z):
    """Единый рельеф карты: городок на гребне, низины, пологие волны.

    Котсуолдский профиль: плато с мягким гребнем через центр, к северо-
    западу — низина с лугами, на юго-востоке — вересковая возвышенность.
    Движок поверх добавит свой шум холмов (hills_*) вне дорожного коридора.
    """
    def bump(cx, cz, rx, rz, rot, amp):
        u = (math.cos(rot) * (x - cx) + math.sin(rot) * (z - cz)) / rx
        v = (-math.sin(rot) * (x - cx) + math.cos(rot) * (z - cz)) / rz
        return amp * math.exp(-(u * u + v * v))

    h = 0.0
    # Гребень городка: с СВ на ЮЗ через центр карты.
    h += bump(120.0, -60.0, 900.0, 520.0, math.radians(-38.0), 6.5)
    # Низина северо-запада (луга Лоуэр-Суэлл).
    h += bump(-1500.0, -1000.0, 1100.0, 800.0, math.radians(20.0), -6.0)
    # Вересковая возвышенность юго-востока.
    h += bump(1500.0, 1200.0, 900.0, 700.0, math.radians(-15.0), 7.5)
    # Пашенное плато запада.
    h += bump(-1900.0, 300.0, 800.0, 700.0, 0.0, 3.5)
    # Мелкая волна — полевые гребни и лощины.
    h += 1.6 * math.sin(x / 210.0 + z / 340.0) + 1.1 * math.cos(x / 130.0 - z / 170.0)
    h += 0.6 * math.sin((x - z) / 90.0)
    # Поля за краями карты подрастают, мир не «обрывается в плоскость».
    d = math.hypot(x, z)
    if d > 1900.0:
        h += 0.0016 * (d - 1900.0) ** 1.12
    return h


# ================================================================= классы
# имя: (покрытие, полуширина, цвет полотна, grip, rolling)
CLASSES = {
    "square": ("Асфальт", 6.5, (0.335, 0.335, 0.35), 1.0, 0.85),
    "street": ("Асфальт", 4.6, (0.335, 0.335, 0.35), 1.0, 0.85),
    "lane": ("Асфальт", 3.2, (0.36, 0.355, 0.36), 1.0, 0.85),
    "country": ("Асфальт", 5.2, (0.36, 0.355, 0.36), 1.0, 0.85),
    "hedgerow": ("Гравий", 3.5, (0.43, 0.365, 0.26), 0.92, 1.1),
    "village": ("Асфальт", 4.0, (0.35, 0.345, 0.355), 1.0, 0.85),
    "village_lane": ("Гравий", 3.0, (0.44, 0.38, 0.28), 0.92, 1.15),
    "track": ("Гравий", 2.6, (0.46, 0.4, 0.3), 0.9, 1.2),
}


# ================================================================= геометрия
def organic(pts, amp, seed, closed=False):
    """Плавный боковой «дрожащий» изгиб ломаной: дорога живая, не линейка.

    Смещение кумулятивно по пройденной хорде, поэтому кривая остаётся
    гладкой. Концы (узлы перекрёстков) не двигаются; у замкнутых петель
    без узлов волна периодична по всей длине.
    """
    rng = random.Random(seed)
    phases = [(rng.uniform(0.0, math.tau), rng.uniform(60.0, 190.0))
              for _ in range(3)]
    amps = (amp, amp * 0.5, amp * 0.25)
    out = []
    acc = 0.0
    for i, (x, z) in enumerate(pts):
        if i > 0:
            acc += math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1])
        wobble = sum(a * math.sin(acc / w + ph)
                     for a, (ph, w) in zip(amps, phases))
        if closed:
            fade = 1.0
        elif i == 0 or i == len(pts) - 1:
            fade = 0.0
        else:
            fade = min(1.0, min(i, len(pts) - 1 - i) / 2.0)
        nx, nz = _normal(pts, i)
        out.append((x + nx * wobble * fade, z + nz * wobble * fade))
    return out


def _normal(pts, i):
    a = pts[max(0, i - 1)]
    b = pts[min(len(pts) - 1, i + 1)]
    dx, dz = b[0] - a[0], b[1] - a[1]
    l = math.hypot(dx, dz) or 1.0
    return -dz / l, dx / l


def fillet(pts, radius=12.0, max_angle=38.0):
    """Скруглить острые углы ломаной дугой (Безье по вершине угла)."""
    if len(pts) < 3:
        return list(pts)
    out = [pts[0]]
    for i in range(1, len(pts) - 1):
        ax, az = pts[i - 1]
        bx, bz = pts[i]
        cx, cz = pts[i + 1]
        v1 = (bx - ax, bz - az)
        v2 = (cx - bx, cz - bz)
        l1 = math.hypot(*v1)
        l2 = math.hypot(*v2)
        if l1 < 1e-6 or l2 < 1e-6:
            continue
        cosang = max(-1.0, min(1.0, (v1[0] * v2[0] + v1[1] * v2[1]) / (l1 * l2)))
        ang = math.degrees(math.acos(cosang))
        if ang > max_angle:
            r = min(radius, l1 * 0.4, l2 * 0.4)
            turn = math.radians(180.0 - ang)
            steps = max(3, int(r * turn / 2.5))
            p0 = (bx - v1[0] / l1 * r, bz - v1[1] / l1 * r)
            p2 = (bx + v2[0] / l2 * r, bz + v2[1] / l2 * r)
            for k in range(steps + 1):
                t = k / steps
                u = 1.0 - t
                out.append((u * u * p0[0] + 2 * u * t * bx + t * t * p2[0],
                            u * u * p0[1] + 2 * u * t * bz + t * t * p2[1]))
            continue
        out.append(pts[i])
    out.append(pts[-1])
    return out


def densify(pts, step=1.5):
    """Ломаная -> плотные точки с высотой terrain()."""
    out = []
    for (x0, z0), (x1, z1) in zip(pts, pts[1:]):
        seg = math.hypot(x1 - x0, z1 - z0)
        n = max(1, int(seg / step))
        for k in range(n):
            t = k / n
            x = x0 + (x1 - x0) * t
            z = z0 + (z1 - z0) * t
            out.append((x, z, terrain(x, z)))
    x, z = pts[-1]
    out.append((x, z, terrain(x, z)))
    return out


# ============================================================ генераторы
def market_square():
    """Рыночная площадь Стау: вытянутая трапеция со скруглёнными углами."""
    raw = [(-92.0, -48.0), (30.0, -62.0), (58.0, -18.0), (46.0, 38.0),
           (-60.0, 58.0), (-92.0, 8.0)]
    loop = fillet(raw + [raw[0]], radius=17.0, max_angle=30.0)[:-1]
    return organic(loop, 2.5, SEED + 1, closed=True), raw


def on_square(raw, corner, toward, shift=0.0):
    """Точка посадки улицы на площадь: смещение вдоль ребра от вершины."""
    ax, az = raw[corner]
    bx, bz = raw[toward]
    l = math.hypot(bx - ax, bz - az)
    t = shift / l
    return (ax + (bx - ax) * t, az + (bz - az) * t)


def radial(points, seed, amp=14.0):
    """Улица от площади: органичная кривая через заданные точки."""
    pts = fillet(points, radius=13.0, max_angle=46.0)
    return organic(pts, amp, seed)


def street_village(points, seed, amp=12.0):
    """Уличная деревня: одна длинная кривая улица через всю деревню."""
    return radial(points, seed, amp)


def winding(a, b, seed, bulge=90.0, amp=16.0):
    """Просёлок A→B: дуга с боковым прогибом + дрожь (hedgerow lane)."""
    ax, az = a
    bx, bz = b
    mx, mz = (ax + bx) / 2.0, (az + bz) / 2.0
    dx, dz = bx - ax, bz - az
    l = math.hypot(dx, dz) or 1.0
    nx, nz = -dz / l, dx / l
    rng = random.Random(seed)
    bow = bulge if rng.random() < 0.5 else -bulge
    mid = (mx + nx * bow, mz + nz * bow)
    third = (ax + dx * 0.3 + nx * bow * 0.6, az + dz * 0.3 + nz * bow * 0.6)
    two = (ax + dx * 0.72 + nx * bow * 0.35, az + dz * 0.72 + nz * bow * 0.35)
    pts = fillet([a, third, mid, two, b], radius=20.0, max_angle=50.0)
    return organic(pts, amp, seed)


def lollipop(loop, attach, seed):
    """Петля-«леденец»: закрытый контур с одним выездом в точке attach."""
    clean = [p for p in loop if math.dist(p, attach) > 0.5]
    pts = [attach] + clean + [attach]
    pts = fillet(pts, radius=9.0, max_angle=42.0)
    return organic(pts, 3.0, seed)


# ================================================================= Roads
def build_roads():
    """Все дороги карты. Каждая: имя -> (класс, ломаная, closed).

    Стыковки: концы дорог совпадают с точками на других дорогах —
    получаются Т- и Y-перекрёстки; римская дорога режется насквозь.
    """
    roads = []

    def add(name, cls, pts, closed=False):
        roads.append({"name": name, "cls": cls, "pts": pts, "closed": closed})

    sq_loop, sq_raw = market_square()

    # -------- Стау-на-Уолде: площадь и радиальные улицы --------
    add("town_square", "square", sq_loop, closed=True)

    n_sq = on_square(sq_raw, 0, 1, shift=28.0)      # север площади
    ne_sq = on_square(sq_raw, 1, 2, shift=10.0)     # северо-восток
    se_sq = on_square(sq_raw, 2, 3, shift=34.0)     # юго-восток
    s_sq = on_square(sq_raw, 3, 4, shift=16.0)      # юг
    sw_sq = on_square(sq_raw, 4, 5, shift=12.0)     # юго-запад (Дигбет)
    w_sq = on_square(sq_raw, 5, 0, shift=14.0)      # запад (Юнион)

    add("high_street", "street", radial(
        [n_sq, (-38.0, -120.0), (-52.0, -230.0), (-30.0, -360.0), (-8.0, -470.0), (10.0, -570.0)],
        SEED + 11))
    add("sheep_street", "street", radial(
        [se_sq, (90.0, 110.0), (160.0, 200.0), (260.0, 280.0), (380.0, 350.0),
         (500.0, 420.0), (620.0, 470.0)], SEED + 12))
    add("digbeth_street", "street", radial(
        [sw_sq, (-158.0, 92.0), (-242.0, 162.0), (-338.0, 238.0), (-424.0, 318.0)],
        SEED + 13))
    add("church_street", "lane", radial(
        [ne_sq, (104.0, -26.0), (172.0, 4.0)], SEED + 14, amp=7.0))
    add("park_street", "street", radial(
        [ne_sq, (86.0, -118.0), (168.0, -196.0), (238.0, -258.0)], SEED + 15))
    add("well_lane", "lane", radial(
        [s_sq, (-4.0, 132.0), (-42.0, 224.0), (14.0, 318.0)], SEED + 16, amp=10.0))
    add("union_street", "street", radial(
        [w_sq, (-168.0, -24.0), (-262.0, -20.0)], SEED + 17, amp=5.0))
    add("oxford_street", "street", radial(
        [se_sq, (150.0, 55.0), (300.0, 90.0), (450.0, 120.0)], SEED + 18, amp=8.0))

    # Задние проулки-«тюры» и петля-новостройка.
    add("quarry_lane", "lane", radial(
        [(-168.0, -24.0), (-232.0, -102.0), (-318.0, -168.0), (-352.0, -282.0)],
        SEED + 21, amp=9.0))
    add("mill_lane", "lane", radial(
        [(14.0, 318.0), (118.0, 362.0), (268.0, 338.0), (431.0, 198.0)],
        SEED + 22, amp=9.0))
    add("nurse_lane", "lane", radial(
        [(172.0, 4.0), (214.0, 74.0), (256.0, 112.0)], SEED + 23, amp=6.0))
    add("park_close", "lane", lollipop(
        [(238.0, -258.0), (332.0, -318.0), (438.0, -296.0), (486.0, -206.0),
         (432.0, -132.0), (326.0, -138.0), (262.0, -196.0)],
        (238.0, -258.0), SEED + 24), closed=True)

    # -------- Страна: римская дорога и B-roads --------
    add("fosse_way", "country", [
        (-252.0, -2350.0), (-258.0, -1750.0), (-262.0, -1150.0), (-264.0, -560.0),
        (-266.0, -120.0), (-258.0, 320.0), (-262.0, 900.0), (-266.0, 1600.0),
        (-264.0, 2350.0)])
    add("north_road", "hedgerow", [
        (10.0, -570.0), (80.0, -820.0), (200.0, -1050.0), (400.0, -1190.0),
        (600.0, -1240.0), (768.0, -980.0)])
    add("chipping_road", "country", [
        (238.0, -258.0), (356.0, -452.0), (540.0, -688.0), (768.0, -980.0),
        (1002.0, -1290.0), (1138.0, -1566.0), (1152.0, -1746.0)])
    add("bourton_road", "country", [
        (-424.0, 318.0), (-560.0, 430.0), (-756.0, 560.0), (-996.0, 718.0),
        (-1290.0, 906.0), (-1640.0, 1148.0), (-2040.0, 1420.0), (-2360.0, 1660.0)])
    add("london_road", "country", [
        (450.0, 120.0), (650.0, 170.0), (900.0, 230.0), (1150.0, 300.0),
        (1400.0, 390.0), (1580.0, 396.0)])

    # -------- Английские грэмджи (хутора) --------
    add("maugersbury_lane", "hedgerow", winding(
        (620.0, 470.0), (1032.0, 668.0), SEED + 41, bulge=60.0))
    add("maugersbury_loop", "lane", lollipop(
        [(1032.0, 668.0), (1128.0, 742.0), (1148.0, 852.0), (1076.0, 932.0), (978.0, 892.0), (952.0, 762.0)],
        (1032.0, 668.0), SEED + 42), closed=True)
    add("swell_lane", "hedgerow", winding(
        (-352.0, -282.0), (-968.0, -712.0), SEED + 43, bulge=-70.0))
    add("swell_loop", "lane", lollipop(
        [(-968.0, -712.0), (-1064.0, -790.0), (-1076.0, -902.0), (-986.0, -962.0), (-896.0, -906.0), (-874.0, -792.0)],
        (-968.0, -712.0), SEED + 44), closed=True)

    # -------- Русские посёлки --------
    # Никольское: уличная деревня, одна улица насквозь.
    add("nikolskoe_street", "village", street_village([
        (1152.0, -1746.0), (1244.0, -1666.0), (1366.0, -1552.0), (1508.0, -1436.0),
        (1672.0, -1342.0), (1868.0, -1268.0), (2090.0, -1218.0), (2318.0, -1196.0)],
        SEED + 51, amp=10.0))
    add("nikolskoe_east", "track", winding(
        (2318.0, -1196.0), (2560.0, -1080.0), SEED + 52, bulge=40.0))
    # Берёзовка: дачный посёлок — улица, кривой переулок и смещённый проезд.
    add("berezovka_street", "village", street_village([
        (-1210.0, 1090.0), (-1380.0, 1200.0), (-1540.0, 1350.0), (-1690.0, 1510.0),
        (-1800.0, 1660.0)], SEED + 55, amp=9.0))
    add("berezovka_lane_1", "village_lane", street_village([
        (-1080.0, 940.0), (-1250.0, 1020.0), (-1420.0, 1120.0), (-1540.0, 1350.0)],
        SEED + 56, amp=6.0))
    add("berezovka_conn", "village_lane", winding(
        (-1250.0, 1020.0), (-1380.0, 1200.0), SEED + 58, bulge=12.0, amp=5.0))
    add("berezovka_lane_2", "village_lane", street_village([
        (-1690.0, 1510.0), (-1550.0, 1480.0), (-1410.0, 1430.0)],
        SEED + 57, amp=7.0))
    add("berezovka_link", "hedgerow", radial(
        [(-1210.0, 1090.0), (-1180.0, 780.0), (-1080.0, 700.0), (-996.0, 718.0)],
        SEED + 60, amp=10.0))
    add("berezovka_fosse", "hedgerow", winding(
        (-1540.0, 1350.0), (-266.0, 1600.0), SEED + 61, bulge=90.0))
    # Заречье: деревня у низины — улица, петля и два проулка.
    add("zarechie_street", "village", street_village([
        (1580.0, 396.0), (1722.0, 358.0), (1886.0, 386.0), (2052.0, 432.0),
        (2218.0, 470.0)], SEED + 65, amp=7.0))
    add("zarechie_lane_n", "village_lane", radial(
        [(1722.0, 358.0), (1690.0, 218.0), (1802.0, 138.0), (1946.0, 172.0),
         (2010.0, 300.0), (2052.0, 432.0)], SEED + 66, amp=8.0))
    add("zarechie_lane_s", "village_lane", radial(
        [(1886.0, 386.0), (1978.0, 508.0), (2134.0, 566.0)], SEED + 67, amp=8.0))
    add("zarechie_south", "hedgerow", winding(
        (2218.0, 470.0), (2384.0, 1010.0), SEED + 68, bulge=60.0))
    # Галкино: деревня вдоль просёлка к югу.
    add("galkino_road", "hedgerow", winding(
        (14.0, 318.0), (-382.0, 1286.0), SEED + 71, bulge=35.0, amp=12.0))
    add("galkino_street", "village", street_village([
        (-382.0, 1286.0), (-352.0, 1462.0), (-408.0, 1638.0), (-372.0, 1806.0),
        (-424.0, 1976.0), (-452.0, 2130.0)], SEED + 72, amp=9.0))

    # -------- Полевые фермерские дороги --------
    add("farm_track_w", "track", winding(
        (-1040.0, 1010.0), (-830.0, 290.0), SEED + 81, bulge=35.0, amp=10.0))
    add("farm_track_e", "track", winding(
        (932.0, 342.0), (706.0, 618.0), SEED + 82, bulge=-40.0, amp=10.0))
    add("farm_track_n", "track", winding(
        (-262.0, -1150.0), (-620.0, -1420.0), SEED + 83, bulge=45.0, amp=10.0))
    return roads


ORDER = [
    "high_street",
    "town_square", "sheep_street", "digbeth_street", "church_street",
    "park_street", "well_lane", "union_street", "oxford_street",
    "quarry_lane", "mill_lane", "nurse_lane", "park_close",
    "fosse_way", "north_road", "chipping_road", "bourton_road",
    "london_road", "maugersbury_lane", "maugersbury_loop", "swell_lane",
    "swell_loop", "nikolskoe_street", "nikolskoe_east", "berezovka_street",
    "berezovka_lane_1", "berezovka_conn", "berezovka_lane_2",
    "berezovka_link", "berezovka_fosse",
    "zarechie_street", "zarechie_lane_n", "zarechie_lane_s",
    "zarechie_south", "galkino_road", "galkino_street",
    "farm_track_w", "farm_track_e", "farm_track_n",
]

# Пятна биомов (x, z, радиус, зона): 0 лес, 1 верещатник, 2 луг,
# 4 пашня, 5 русская деревня, 6 английский городок/грэмджи.
BIOME_SPOTS = [
    (-30.0, -12.0, 300.0, 6),      # Стау: площадь и радиусы
    (330.0, -236.0, 150.0, 6),     # Park Close
    (1064.0, 774.0, 130.0, 6),     # Моджерсбери
    (-1010.0, -800.0, 120.0, 6),   # Лоуэр-Суэлл
    (1750.0, -1480.0, 215.0, 5),   # Никольское
    (-1500.0, 1300.0, 240.0, 5),   # Берёзовка
    (1950.0, 360.0, 175.0, 5),     # Заречье
    (-400.0, 1560.0, 145.0, 5),    # Галкино
    (-820.0, -1650.0, 460.0, 0),   # большой лесной блок на СЗ
    (1050.0, 1420.0, 540.0, 0),
    (-1700.0, -200.0, 580.0, 0),  # густой западный бор
    (700.0, -1150.0, 520.0, 0),   # северный смешанный лес
    (1750.0, 150.0, 430.0, 0),    # восточная лесная гряда
    (-300.0, 950.0, 420.0, 0),    # лес между рекой и полями    # лесной блок на ЮВ
    (1520.0, 1180.0, 470.0, 1),    # верещатник
    (-620.0, -900.0, 380.0, 2),    # луга Лоуэр-Суэлл
    (-1900.0, 320.0, 500.0, 4),    # пашенное плато запада
    (700.0, -700.0, 380.0, 4),     # пашни СВ
]


# ================================================================= запись
def write_street(name, pts, closed, path):
    intent = densify(pts)
    ctrl = kit.select_controls(intent, max_gap=46.0, min_gap=13.0)
    kit.write_curve(ctrl, path, closed=closed)
    return intent


def sample_written(path):
    ctrl = model.load_curve(path)
    return [(p[0], p[2], p[1]) for p in model.sample_curve(ctrl, 1.0)]


def check_street(path, intent):
    samples = sample_written(path)
    sacc = kit.xz_distances(samples)
    iacc = kit.xz_distances(intent)
    total = min(sacc[-1], iacc[-1])

    def h_at(arr, acc, xz):
        j = 0
        while j < len(acc) - 2 and acc[j + 1] < xz:
            j += 1
        t = (xz - acc[j]) / max(1e-6, acc[j + 1] - acc[j])
        return arr[j][2] + (arr[j + 1][2] - arr[j][2]) * t

    worst_h = 0.0
    for xz in range(5, max(6, int(total) - 5), 5):
        worst_h = max(worst_h, abs(h_at(samples, sacc, float(xz))
                                   - h_at(intent, iacc, float(xz))))
    worst_grade = 0.0
    for i in range(1, len(samples)):
        dxz = math.dist(samples[i - 1][:2], samples[i][:2])
        if dxz > 0.01:
            worst_grade = max(worst_grade,
                              abs(samples[i][2] - samples[i - 1][2]) / dxz)
    return worst_h <= 0.6 and worst_grade <= 0.14, worst_h, worst_grade


def junction_points(roads_by_name):
    """Точки перекрёстков: концы дорог (стыковки Т- и Y-узлов)."""
    points = []
    for road in roads_by_name.values():
        points.append(tuple(round(v, 1) for v in road["pts"][0]))
        points.append(tuple(round(v, 1) for v in road["pts"][-1]))
    return points


def _near_junction(x, z, junctions, reach=16.0):
    for jx, jz in junctions:
        if math.hypot(x - jx, z - jz) < reach:
            return True
    return False


def crossing_angle(sa, sb, junctions=()):
    """Минимальный угол пересечения двух улиц (град) вне зон перекрёстков.

    Рамки рядом с узлами стыковки пропускаются: улицы, выходящие из одной
    точки площади или заканчивающиеся друг в друге, законно «почти
    параллельны» у самого перекрёстка.
    """
    best = 90.0
    for i in range(0, len(sa) - 1, 8):
        ax, az = sa[i][0], sa[i][1]
        bx, bz = sa[i + 1][0], sa[i + 1][1]
        dax, daz = bx - ax, bz - az
        la = math.hypot(dax, daz)
        if la < 1e-6:
            continue
        if _near_junction(ax, az, junctions) or _near_junction(bx, bz, junctions):
            continue
        for j in range(0, len(sb) - 1, 8):
            cx, cz = sb[j][0], sb[j][1]
            dx, dz = sb[j + 1][0], sb[j + 1][1]
            dbx, dbz = dx - cx, dz - cz
            lb = math.hypot(dbx, dbz)
            if lb < 1e-6:
                continue
            if _near_junction(cx, cz, junctions) or _near_junction(dx, dz, junctions):
                continue
            t = max(0.0, min(1.0, ((ax - cx) * dbx + (az - cz) * dbz) / (lb * lb)))
            px, pz = cx + dbx * t, cz + dbz * t
            if math.hypot(ax - px, az - pz) < 7.0:
                cosang = abs((dax * dbx + daz * dbz) / (la * lb))
                ang = math.degrees(math.acos(max(-1.0, min(1.0, cosang))))
                best = min(best, ang)
    return best


def parallel_run(sa, sb, junctions=(), gap=13.0, run=60.0):
    """Две дороги идут рядом (не пересекаясь) дольше `run` метров?"""
    near = 0
    subset_a = sa[::4]
    for pa in subset_a:
        if _near_junction(pa[0], pa[1], junctions):
            continue
        bxz = min(math.hypot(pa[0] - pb[0], pa[1] - pb[1]) for pb in sb[::4])
        if bxz < gap:
            near += 1
    step_a = kit.xz_distances(subset_a)[-1] / max(1, len(subset_a) - 1)
    return near * max(step_a, 1.0) > run


def xyz_distances(pts):
    """Сквозная длина по 3D-точкам — как Curve3D у движка (с высотой)."""
    out = [0.0]
    for i in range(1, len(pts)):
        out.append(out[-1] + math.dist(pts[i - 1], pts[i]))
    return out


def main():
    roads = {r["name"]: r for r in build_roads()}
    assert set(ORDER) == set(roads), set(ORDER) ^ set(roads)
    print("дорог: %d" % len(roads))

    import glob
    for old in glob.glob(os.path.join(TRACKS, "stage_openworld_road_*.tres")):
        os.remove(old)
        print("  удалён %s" % os.path.basename(old))

    total = 0.0
    all_ok = True
    samples = {}
    lengths = {}
    intents = {}
    for name in ORDER:
        road = roads[name]
        path = os.path.join(TRACKS, "stage_openworld_%s.tres" % name)
        intent = write_street(name, road["pts"], road["closed"], path)
        ok, dh, grade = check_street(path, intent)
        samples[name] = sample_written(path)
        lengths[name] = xyz_distances(samples[name])[-1]
        intents[name] = intent
        total += lengths[name]
        flag = "OK" if ok else "ПРОВАЛ"
        print("  %-18s %-12s %5.0f м  Δ%.2f м  уклон %.1f%%  %s"
              % (name, road["cls"], lengths[name], dh, grade * 100.0, flag))
        all_ok = all_ok and ok
    print("\nсуммарно: %.1f км" % (total / 1000.0))

    print("\nострые пересечения (< 22°):")
    junctions = junction_points(roads)
    sharp = 0
    for i, a in enumerate(ORDER):
        for b in ORDER[i + 1:]:
            ang = crossing_angle(samples[a], samples[b], junctions)
            if ang < 22.0:
                sharp += 1
                print("  %s x %s: %.0f°" % (a, b, ang))
    if sharp == 0:
        print("  нет")
    print("\nпараллельные «чуланы» (рядом > 60 м):")
    runs = 0
    for i, a in enumerate(ORDER):
        for b in ORDER[i + 1:]:
            if parallel_run(samples[a], samples[b], junctions):
                runs += 1
                print("  %s ~ %s" % (a, b))
    if runs == 0:
        print("  нет")

    emit_track_config(order=ORDER, lengths=lengths, roads=roads)
    emit_scenery_config()

    print("\nитог: %s" % ("OK" if all_ok and sharp == 0 else "ЕСТЬ ПРОБЛЕМЫ"))

    import plot_stage_plan
    plan = plot_stage_plan.build_stage_plan(
        TRACK_PATH,
        os.path.join(ROOT, "docs", "previews", "openworld_stage_plan.png"),
    )
    print("план: %s" % plan)
    return 0 if all_ok and sharp == 0 else 1


# ================================================== конфиг трассы
def emit_track_config(order, lengths, roads):
    """Переписывает stage_openworld.tres: новые кривые + route_sections."""
    ext = []
    for idx, name in enumerate(order):
        rid = "%d_%s" % (idx + 1, name)
        ext.append('[ext_resource type="Curve3D" path="res://data/tracks/stage_openworld_%s.tres" id="%s"]'
                   % (name, rid))
    ext.append('[ext_resource type="Script" path="res://scripts/data/rally_track_config.gd" id="1_script"]')
    ext.append('[ext_resource type="Script" path="res://scripts/data/rally_route_section.gd" id="sec_script"]')

    cum = 0.0
    subs = []
    arr = []
    for idx, name in enumerate(order):
        surface, half, color, grip, rolling = CLASSES[roads[name]["cls"]]
        arr.append('SubResource("RallyRouteSection_%s")' % name)
        subs.append(
            '[sub_resource type="Resource" id="RallyRouteSection_%s"]\n'
            'script = ExtResource("sec_script")\n'
            'start_distance = %.1f\n'
            'title = "%s"\n'
            'surface_name = "%s"\n'
            'half_width = %.1f\n'
            'road_color = Color(%.3f, %.3f, %.3f, 1)\n'
            'grip = %.2f\n'
            'rolling = %.2f\n'
            'transition_length = %.1f\n'
            % (name, cum if idx == 0 else cum + 2.0, name, surface, half,
               color[0], color[1], color[2], grip, rolling,
               60.0 if idx > 0 else 0.0))
        cum += lengths[name]

    curves = ", ".join('ExtResource("%d_%s")' % (idx + 2, name)
                       for idx, name in enumerate(order[1:]))
    text = (
        '[gd_resource type="Resource" script_class="RallyTrackConfig" format=3]\n\n'
        + "\n".join(ext)
        + "\n\n" + "\n".join(subs)
        + "\n\n[resource]\n"
        'script = ExtResource("1_script")\n'
        'id = "openworld"\n'
        'display_name = "ПРОСЁЛОЧНАЯ"\n'
        'description = "Открытый мир по образцу реальных поселений: английский '
        'городок Стау-на-Уолде (рыночная площадь, радиальные улицы, римская '
        'Fosse Way) и русские посёлки (уличные деревни, дачи, хутора) среди '
        'пашен, лугов, лесов и верещатников. Асфальт в городке, гравий на '
        'просёлках. Свободная езда без таймера и финиша; R возвращает на дорогу."\n'
        'surface_name = "Смешанное"\n'
        'difficulty = 2\n'
        'target_time = 600.0\n'
        'road_curve = ExtResource("1_high_street")\n'
        'extra_road_curves = Array[Curve3D]([' + curves + '])\n'
        'route_sections = Array[ExtResource("sec_script")]([' + ", ".join(arr) + '])\n'
        'road_half_width = 4.6\n'
        'road_shoulder = 1.6\n'
        'road_step = 2.0\n'
        'road_camber = 0.04\n'
        'offroad_grip = 0.8\n'
        'stream_world = true\n'
        'free_roam = true\n'
        'terrain_margin = 170.0\n'
        'terrain_cell = 3.5\n'
        'terrain_seed = 31415\n'
        'hills_height = 8.0\n'
        'hills_frequency = 0.0021\n'
        'ridge_height = 0.0\n'
        'ridge_frequency = 0.0012\n'
        'hills_fade_start = 14.0\n'
        'hills_fade_length = 110.0\n'
        'max_terrain_slope_deg = 32.0\n'
        'road_ditch_depth = 0.35\n'
        'detail_height = 0.35\n'
        'embankment_slope_deg = 18.0\n'
        'embankment_min_width = 5.0\n'
        'embankment_max_width = 42.0\n'
        'road_feature_height = 0.5\n'
        'road_feature_spacing = 520.0\n'
        'bumps_amplitude = 0.05\n'
        'bumps_wavelength = 13.0\n'
        'bumps_roughness = 0.012\n'
        'bumps_cross = 0.0\n'
        'stage_scene = "res://scenes/rally_stage_openworld.tscn"\n'
        'use_baked_props = false\n'
        'procedural_scenery = true\n'
        'scenery_density = 0.75\n'
        'spawn_route_markers = false\n'
        'spawn_edge_posts = false\n'
        'checkpoint_interval = 0.0\n'
        'spawn_checkpoints = false\n'
        'ground_color = Color(0.4, 0.48, 0.24, 1)\n'
        'ground_color_2 = Color(0.5, 0.54, 0.3, 1)\n'
        'rock_color = Color(0.38, 0.38, 0.36, 1)\n'
        'road_color = Color(0.43, 0.36, 0.26, 1)\n'
        'road_color_2 = Color(0.52, 0.45, 0.33, 1)\n'
        'shoulder_color = Color(0.4, 0.35, 0.25, 1)\n'
        'sky_top_color = Color(0.3, 0.55, 0.85, 1)\n'
        'sky_horizon_color = Color(0.78, 0.85, 0.9, 1)\n'
        'fog_color = Color(0.78, 0.85, 0.9, 1)\n'
        'fog_near = 150.0\n'
        'fog_far = 950.0\n'
        'night_mode = false\n'
        'sun_color = Color(1, 0.97, 0.9, 1)\n'
        'ambient_color = Color(0.6, 0.66, 0.75, 1)\n'
        'ambient_energy = 0.55\n'
        'exposure = 1.05\n'
        'fog_density = 0.0006\n'
        'volumetric_fog = false\n'
        'sun_energy = 1.3\n'
        'sun_pitch = -42.0\n'
        'sun_yaw = 35.0\n'
        'grip_scale = 1.0\n'
    )
    from author_openworld_landscape import apply_landscape
    text = apply_landscape(text)
    with open(TRACK_PATH, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("\nконфиг трассы: %s (секций покрытия: %d)" % (TRACK_PATH, len(subs)))


def emit_scenery_config():
    """openworld_scenery.tres: пространственные биомы + пятна поселений."""
    biomes = ["forest", "heath", "meadow", "roadside", "arable", "village", "town"]
    ext = [
        '[ext_resource type="Script" path="res://scripts/data/rally_scenery_config.gd" id="1_scenery"]',
        '[ext_resource type="Script" path="res://scripts/data/rally_scenery_biome.gd" id="biome_type"]',
    ]
    for b in biomes:
        ext.append('[ext_resource type="Resource" path="res://data/biomes/%s.tres" id="%s"]' % (b, b))
    spots = "PackedVector3Array(%s)" % ", ".join(
        "%.1f, %.1f, %.1f" % (x, z, r) for x, z, r, _ in BIOME_SPOTS)
    zones = "PackedInt32Array(%s)" % ", ".join(str(z) for _, _, _, z in BIOME_SPOTS)
    biome_arr = ", ".join('ExtResource("%s")' % b for b in biomes)
    text = (
        '[gd_resource type="Resource" script_class="RallySceneryConfig" format=3]\n\n'
        + "\n".join(ext)
        + "\n\n[resource]\n"
        'script = ExtResource("1_scenery")\n'
        'sample_step = 9.0\n'
        'attempts_per_step = 6\n'
        'success_chance = 0.72\n'
        'density_multiplier = 6.0\n'
        'min_offset_plain = 5.0\n'
        'max_offset = 360.0\n'
        'roadside_prop_chance = 0.12\n'
        'forest_in_all_zones = false\n'
        'cluster_floor = 0.65\n'
        'tree_spacing_scale = 0.72\n'
        'biome_length = 500.0\n'
        'biomes = Array[ExtResource("biome_type")]([' + biome_arr + '])\n'
        'spatial_biomes = true\n'
        'world_forest = true\n'
        'biome_spots = ' + spots + '\n'
        'biome_spot_zones = ' + zones + '\n'
        'ground_cover_density = 2.4\n'
        'extra_grass_density = 2.0\n'
        'ground_cover_attempts_per_step = 10\n'
        'max_instances = 500000\n'
        'ps1_filter = true\n'
    )
    with open(SCENERY_PATH, "w", encoding="utf-8") as handle:
        handle.write(text)
    print("конфиг обстановки: %s (пятен: %d)" % (SCENERY_PATH, len(BIOME_SPOTS)))


if __name__ == "__main__":
    sys.exit(main())
